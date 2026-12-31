package org.vera20k

import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.nio.charset.StandardCharsets
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.BasicFileAttributes
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipException
import java.util.zip.ZipInputStream

/**
 * Owns one import until copying, publication and cleanup have finished.
 *
 * The copy lands in a staging directory, so a failed or cancelled import leaves
 * the previously working installation alone: only the atomic replacement of
 * `VERA.INI` at the end makes the new folder visible to the engine.
 */
internal class AssetImportJob private constructor() : AutoCloseable {
    @Volatile
    private var cancelled = false

    private var published = false

    /** What a cancel also stops: a wait inside the platform. */
    private var onCancel: Runnable? = null

    /** Thrown when the player abandons an import part-way through. */
    class Cancelled internal constructor() : IOException("Import cancelled")

    fun interface Copy {
        /**
         * Fills [directory] and returns its game folder: [directory] itself,
         * or the folder inside it that holds the game. The config names that
         * folder once [run] has renamed [directory] into an installation.
         */
        @Throws(IOException::class)
        fun into(directory: File): File
    }

    fun interface Config {
        @Throws(IOException::class)
        fun publish(directory: File)
    }

    /** Takes the bytes each write added, for the card's progress line. */
    fun interface Progress {
        fun copied(bytes: Long)
    }

    /**
     * The unpacked files need [needed] bytes (-1 when the device ran out
     * part-way and the total is not known here) and the device has [free].
     */
    class NoSpace(val needed: Long, val free: Long) :
        IOException("not enough free space: " + (needed shr 20) + " MB needed, " + (free shr 20) + " MB free")

    @Synchronized
    private fun cancel(): Boolean {
        if (published) return false
        cancelled = true
        onCancel?.run()
        return true
    }

    /**
     * Runs [action] when the player cancels, or at once if they already have:
     * a wait inside the platform, such as a cloud provider fetching the whole
     * ZIP before its first byte, cannot poll [checkCancelled].
     */
    @Synchronized
    fun whenCancelled(action: Runnable) {
        if (cancelled) action.run() else onCancel = action
    }

    @Throws(Cancelled::class)
    fun checkCancelled() {
        if (cancelled) throw Cancelled()
    }

    /**
     * Copies into a new staging folder, renames it into an installation and
     * only then points VERA.INI at it. Returns the installed game folder.
     */
    @Throws(IOException::class)
    fun run(filesDirectory: File, copy: Copy, config: Config): File {
        checkCancelled()
        // The old installation stays selected throughout the copy. Only the
        // final atomic config replacement makes this new directory visible.
        val staging = Files.createTempDirectory(filesDirectory.toPath(), STAGING_PREFIX)
        // Where the copy is: staging, then the installation it becomes.
        var current = staging
        try {
            val game = copy.into(staging.toFile()).toPath()
            if (!game.startsWith(staging)) throw IOException("the copy named a folder outside the import")
            return synchronized(this) {
                checkCancelled()
                // Renamed before VERA.INI can name it: a folder that still
                // has the staging name is never an installation, so the next
                // import may remove it after a kill ([removeAbandoned]).
                val installed = staging.resolveSibling(
                    INSTALLED_PREFIX + staging.fileName.toString().removePrefix(STAGING_PREFIX),
                )
                Files.move(staging, installed, StandardCopyOption.ATOMIC_MOVE)
                current = installed
                val installedGame = installed.resolve(staging.relativize(game)).toFile()
                // The engine owns profile location, native encodings and the
                // atomic write. A failure leaves the old selection in place.
                config.publish(installedGame)
                published = true
                installedGame
            }
        } finally {
            if (!published) deleteTree(current)
        }
    }

    /**
     * Deletes the staging folders of imports the process died in. Their
     * cleanup never ran and nothing else removes them, and each can hold the
     * space this import needs. Only the job that holds admission calls this,
     * so no running import's folder is among them. Installations, from this
     * version or earlier, never carry the staging name.
     */
    fun removeAbandoned(filesDirectory: File) {
        val leftovers = filesDirectory.listFiles().orEmpty()
            .filter { it.isDirectory && it.name.startsWith(STAGING_PREFIX) }
        val hdLeftovers = File(filesDirectory, "Mods").listFiles().orEmpty()
            .filter { it.isDirectory && it.name.startsWith(HD_STAGING_PREFIX) }
        for (leftover in leftovers + hdLeftovers) {
            try {
                deleteTree(leftover.toPath())
            } catch (_: IOException) {
                // What stays costs only space, and the free-space check says so.
            }
        }
    }

    /**
     * Streams a ZIP of the installation into [directory] and returns its game
     * folder: the one folder nearest the top that holds the retail archives,
     * usually the folder that was zipped.
     *
     * A stream reaches the ZIP's own list of entries only at its end, so the
     * archives are checked once every entry is out, still before [run]
     * publishes anything.
     */
    @Throws(IOException::class)
    fun unzip(input: InputStream, directory: File, progress: Progress): File {
        unpack(input, directory, progress)
        return gameFolder(directory)
    }

    /**
     * The import's ZIPs, all unpacked into [directory]: the resource pack
     * alone (`Yuri's Revenge/` beside `VERA HD/`), or the older game ZIP and
     * HD pack picked together, whose top folders differ the same way. Returns
     * the game folder, found once every ZIP is out; [adoptHdPack] moves the HD
     * mod to `Mods` once [run] has published the game.
     */
    @Throws(IOException::class)
    fun unzipAll(inputs: List<() -> InputStream>, directory: File, progress: Progress): File {
        for (open in inputs) open().use { unpack(it, directory, progress) }
        return gameFolder(directory)
    }

    /**
     * Moves the `VERA HD` folder an import unpacked beside its game folder
     * into [mods], replacing an older pack, so the next start plays it
     * (`HD_MOD`). [game] is the installed game folder [run] returned, inside
     * [filesDirectory]. Returns whether there was one to move.
     */
    @Throws(IOException::class)
    fun adoptHdPack(filesDirectory: File, game: File, mods: File): Boolean {
        val files = filesDirectory.toPath()
        var installation = game.toPath()
        while (installation.parent != null && installation.parent != files) installation = installation.parent
        if (installation.parent != files) return false
        val pack = installation.resolve(HD_FOLDER)
        if (!Files.isDirectory(pack)) return false
        makeDirectory(mods)
        replaceHdPack(pack, mods)
        return true
    }

    /** Puts [pack] at `Mods/VERA HD`; an older pack goes only once it is there. */
    private fun replaceHdPack(pack: Path, mods: File) {
        val target = File(mods, HD_FOLDER).toPath()
        val aside = Files.createTempDirectory(mods.toPath(), HD_STAGING_PREFIX)
        try {
            // The old pack moves into a staging folder, which goes below.
            if (Files.exists(target)) Files.move(target, aside.resolve("old"), StandardCopyOption.ATOMIC_MOVE)
            Files.move(pack, target, StandardCopyOption.ATOMIC_MOVE)
        } finally {
            deleteTree(aside)
        }
    }

    /**
     * Unpacks the VERA HD pack straight into `Mods/VERA HD`, the folder iOS
     * players drop it in and the engine plays by default (`HD_MOD`). The ZIP
     * is read once from the picked document: nothing is copied in first. An
     * older pack is replaced only once the new one is whole.
     */
    @Throws(IOException::class)
    fun installHdPack(input: InputStream, mods: File, progress: Progress) {
        makeDirectory(mods)
        val staging = Files.createTempDirectory(mods.toPath(), HD_STAGING_PREFIX)
        try {
            // The resource pack's game folder is not written: Add Mod only
            // replaces the HD mod.
            unpack(input, staging.toFile(), progress, only = HD_FOLDER)
            val pack = staging.resolve(HD_FOLDER)
            if (!Files.isDirectory(pack)) throw IOException("that ZIP is not the HD pack")
            checkCancelled()
            replaceHdPack(pack, mods)
        } finally {
            deleteTree(staging)
        }
    }

    @Throws(IOException::class)
    private fun unpack(input: InputStream, directory: File, progress: Progress, only: String? = null) {
        var entries = 0
        try {
            // A name without the ZIP's UTF-8 flag decodes as Latin-1, which
            // takes every byte: a folder named in a Windows code page must not
            // stop the import. The retail files' own names are ASCII either way.
            // The buffer matters: ZipInputStream reads its source 512 bytes at a
            // time.
            ZipInputStream(input.buffered(BUFFER_BYTES), StandardCharsets.ISO_8859_1).use { zip ->
                val buffer = ByteArray(BUFFER_BYTES)
                while (true) {
                    checkCancelled()
                    val entry = zip.nextEntry ?: break
                    entries++
                    // The stream skips an entry's data when the next is asked for.
                    if (only != null && entry.name.split('/', '\\').first() != only) continue
                    val out = entryFile(directory, entry.name)
                    if (entry.isDirectory || entry.name.endsWith('\\')) {
                        makeDirectory(out)
                        continue
                    }
                    makeDirectory(out.parentFile ?: throw IOException("cannot create ${entry.name}"))
                    FileOutputStream(out).buffered(BUFFER_BYTES).use { output ->
                        while (true) {
                            checkCancelled()
                            val count = zip.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                            progress.copied(count.toLong())
                        }
                    }
                }
            }
        } catch (damaged: IOException) {
            // A full device fails the write with ENOSPC: say so in the
            // player's words, not the platform's.
            if (isStorageFull(damaged)) throw NoSpace(-1, directory.usableSpace)
            // The stream's own words for a damaged or cut-off ZIP, or one it
            // cannot stream (an uncompressed entry whose size follows its
            // data), tell a player nothing on their own.
            if (damaged !is ZipException && damaged !is EOFException) throw damaged
            throw IOException(
                "cannot read that ZIP (${damaged.message}); copy it again or zip the game folder again",
                damaged,
            )
        }
        // Not a ZIP at all, or one part of a split ZIP: no entry starts it.
        if (entries == 0) throw IOException("found no files in that ZIP")
    }

    override fun close() {
        ACTIVE.compareAndSet(this, null)
    }

    // `@JvmStatic` keeps `begin`, `cancelActive` and `child` callable as
    // `AssetImportJob.begin()` from Java, as AssetImportJobTest calls them;
    // without it Java sees them only on `AssetImportJob.Companion`.
    companion object {
        private val ACTIVE = AtomicReference<AssetImportJob?>(null)

        /** What the engine opens directly; a folder without these is not RA2. */
        private val REQUIRED_ARCHIVES = listOf("ra2md.mix", "ra2.mix")

        /** How much a ZIP copy reads and writes at a time. */
        private const val BUFFER_BYTES = 1 shl 16

        /** A folder an import is still filling. */
        private const val STAGING_PREFIX = "ra2-staging-"

        /** A published installation; VERA.INI names one of these. */
        private const val INSTALLED_PREFIX = "ra2-import-"

        /** The HD pack's one top folder, and the mod `config.rs` plays by default. */
        const val HD_FOLDER = "VERA HD"

        /** An HD pack still unpacking, beside the `Mods/VERA HD` it becomes. */
        private const val HD_STAGING_PREFIX = ".vera-hd-"

        /** The resource pack's game folder, beside [HD_FOLDER]. */
        private const val PACK_GAME_FOLDER = "Yuri's Revenge"

        /** Free space kept beyond the unpacked files. */
        const val SPARE_BYTES = 64L shl 20

        /**
         * Whether Add Mod reads a ZIP whose first entry is [name] as the HD
         * pack: the HD pack itself, or the resource pack, whose HD mod sits
         * beside the game folder in either order.
         */
        @JvmStatic
        fun isHdPack(name: String): Boolean =
            name.split('/', '\\').first().let { it == HD_FOLDER || it == PACK_GAME_FOLDER }

        /** Whether [error] is a write the full device refused (ENOSPC). */
        @JvmStatic
        fun isStorageFull(error: Throwable): Boolean {
            var cause: Throwable? = error
            while (cause != null) {
                val message = cause.message.orEmpty()
                if ("ENOSPC" in message || "No space left" in message) return true
                cause = cause.cause
            }
            return false
        }

        /**
         * The bytes a ZIP's entries unpack to, summed from its central
         * directory, ZIP64 included: the free space an import needs, known
         * before the first entry is written. Null when [channel] cannot be
         * read that way, as a pipe from a cloud provider cannot. With [only],
         * the entries under that top folder alone (Add Mod's HD mod).
         */
        @JvmStatic
        @JvmOverloads
        fun unpackedSize(channel: FileChannel, only: String? = null): Long? = try {
            centralDirectorySize(channel, only)
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        } catch (_: IndexOutOfBoundsException) {
            null
        }

        /** The entries' unpacked bytes; with [only], those under that top folder alone. */
        private fun centralDirectorySize(channel: FileChannel, only: String?): Long? {
            val size = channel.size()
            if (size < 22) return null
            // The end record is last, after a comment of at most 65535 bytes.
            val tailLength = minOf(size, 22L + 0xFFFF).toInt()
            val tail = readAt(channel, size - tailLength, tailLength)
            var end = tailLength - 22
            while (end >= 0 && tail.getInt(end) != 0x06054b50) end--
            if (end < 0) return null
            var entries = (tail.getShort(end + 10).toLong() and 0xFFFF)
            var directorySize = tail.getInt(end + 12).toLong() and 0xFFFFFFFFL
            var directoryOffset = tail.getInt(end + 16).toLong() and 0xFFFFFFFFL
            // A ZIP64 locator sits right before the end record.
            if (end >= 20 && tail.getInt(end - 20) == 0x07064b50) {
                val record = readAt(channel, tail.getLong(end - 20 + 8), 56)
                if (record.getInt(0) != 0x06064b50) return null
                entries = record.getLong(32)
                directorySize = record.getLong(40)
                directoryOffset = record.getLong(48)
            }
            // A real pack's directory is a few MB; a bigger one is not a pack.
            if (directorySize > (256L shl 20) || directoryOffset + directorySize > size) return null
            val directory = readAt(channel, directoryOffset, directorySize.toInt())
            var total = 0L
            var at = 0
            for (index in 0L until entries) {
                if (directory.getInt(at) != 0x02014b50) return null
                var unpacked = directory.getInt(at + 24).toLong() and 0xFFFFFFFFL
                val nameLength = directory.getShort(at + 28).toInt() and 0xFFFF
                val extraLength = directory.getShort(at + 30).toInt() and 0xFFFF
                val commentLength = directory.getShort(at + 32).toInt() and 0xFFFF
                if (unpacked == 0xFFFFFFFFL) {
                    // The ZIP64 field's first value is the unpacked size.
                    var extra = at + 46 + nameLength
                    val extraEnd = extra + extraLength
                    while (extra + 4 <= extraEnd) {
                        val id = directory.getShort(extra).toInt() and 0xFFFF
                        val length = directory.getShort(extra + 2).toInt() and 0xFFFF
                        if (id == 1 && length >= 8) {
                            unpacked = directory.getLong(extra + 4)
                            break
                        }
                        extra += 4 + length
                    }
                }
                val counted = only == null || run {
                    val name = String(ByteArray(nameLength) { directory.get(at + 46 + it) }, StandardCharsets.ISO_8859_1)
                    name.split('/', '\\').first() == only
                }
                if (counted) total += unpacked
                at += 46 + nameLength + extraLength + commentLength
            }
            return total
        }

        private fun readAt(channel: FileChannel, position: Long, length: Int): ByteBuffer {
            val buffer = ByteBuffer.allocate(length).order(ByteOrder.LITTLE_ENDIAN)
            while (buffer.hasRemaining()) {
                if (channel.read(buffer, position + buffer.position()) < 0) throw EOFException()
            }
            buffer.flip()
            return buffer
        }

        /**
         * Which retail archives a folder of [names] lacks, compared without
         * case. The engine opens both directly, so a folder without them cannot
         * be a Yuri's Revenge installation.
         */
        fun missingArchives(names: Iterable<String>): List<String> {
            val present = names.mapTo(HashSet()) { it.lowercase() }
            return REQUIRED_ARCHIVES.filterNot(present::contains)
        }

        /** The import this process is running, or `null` when one already is. */
        @JvmStatic
        fun begin(): AssetImportJob? {
            val job = AssetImportJob()
            return if (ACTIVE.compareAndSet(null, job)) job else null
        }

        /** Ask the running import to stop; false when it already published. */
        @JvmStatic
        fun cancelActive(): Boolean = ACTIVE.get()?.cancel() ?: false

        /**
         * A child of [directory] named by the chosen provider.
         *
         * A DocumentsProvider controls display names; they are not trusted
         * paths.
         * https://developer.android.com/privacy-and-security/risks/untrustworthy-contentprovider-provided-filename
         */
        @JvmStatic
        @Throws(IOException::class)
        fun child(directory: File, name: String): File {
            if (name.isEmpty() || name == "." || name == ".." ||
                name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name.indexOf('\u0000') >= 0 ||
                File(name).isAbsolute
            ) {
                throw IOException("Invalid file name in the chosen folder")
            }
            val child = File(directory, name).canonicalFile
            if (directory.canonicalFile != child.parentFile) {
                throw IOException("File escapes the import folder")
            }
            return child
        }

        /**
         * The file a ZIP entry names inside [directory].
         *
         * A ZIP names its own entries: an absolute name or a `..` step would
         * write outside the import (zip slip), so either refuses the whole ZIP,
         * and every step still passes [child]. `\` separates steps too, as some
         * Windows tools write it.
         * https://developer.android.com/privacy-and-security/risks/zip-path-traversal
         */
        @Throws(IOException::class)
        private fun entryFile(directory: File, name: String): File {
            val steps = name.split('/', '\\')
            if (name.startsWith('/') || name.startsWith('\\') || ".." in steps) {
                throw IOException("the ZIP has a path outside its folder: $name")
            }
            return steps.filter { it.isNotEmpty() && it != "." }.fold(directory, ::child)
        }

        @Throws(IOException::class)
        private fun makeDirectory(directory: File) {
            if (!directory.isDirectory && !directory.mkdirs()) {
                throw IOException("cannot create ${directory.name}")
            }
        }

        /**
         * The unpacked ZIP's game folder: the one folder that holds the retail
         * archives, searched a level at a time from [directory] down. A zipped
         * folder keeps everything under its own name, sometimes under the
         * folder above it too, and a name in a Windows code page whose second
         * byte is `\` unpacks as one folder more. Two at the same level refuse
         * the ZIP: either could be the game.
         */
        @Throws(IOException::class)
        private fun gameFolder(directory: File): File {
            var level = listOf(directory)
            var closest = REQUIRED_ARCHIVES
            while (level.isNotEmpty()) {
                val below = mutableListOf<File>()
                val games = mutableListOf<File>()
                for (folder in level) {
                    val (folders, files) = folder.listFiles().orEmpty().partition { it.isDirectory }
                    val missing = missingArchives(files.map { it.name })
                    if (missing.isEmpty()) games += folder
                    if (missing.size < closest.size) closest = missing
                    below += folders
                }
                when (games.size) {
                    0 -> level = below
                    1 -> return games[0]
                    else -> throw IOException("that ZIP holds more than one game folder")
                }
            }
            throw IOException("that ZIP has no " + closest.joinToString(" or "))
        }

        @Throws(IOException::class)
        private fun deleteTree(root: Path) {
            Files.walkFileTree(
                root,
                object : SimpleFileVisitor<Path>() {
                    override fun visitFile(
                        file: Path,
                        attributes: BasicFileAttributes,
                    ): FileVisitResult {
                        Files.delete(file)
                        return FileVisitResult.CONTINUE
                    }

                    override fun postVisitDirectory(
                        directory: Path,
                        error: IOException?,
                    ): FileVisitResult {
                        if (error != null) throw error
                        Files.delete(directory)
                        return FileVisitResult.CONTINUE
                    }
                },
            )
        }
    }
}
