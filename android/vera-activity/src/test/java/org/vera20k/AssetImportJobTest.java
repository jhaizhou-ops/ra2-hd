package org.vera20k;

import static org.junit.Assert.*;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

public class AssetImportJobTest {
    @Rule public TemporaryFolder temporary = new TemporaryFolder();

    @Test public void rejectsTraversalAndSymlinksOutsideTheImportFolder() throws Exception {
        File directory = temporary.newFolder("import");
        Path outside = temporary.newFile("VERA.INI").toPath();
        assertThrows(IOException.class, () -> AssetImportJob.child(directory, "../VERA.INI"));
        assertThrows(IOException.class, () -> AssetImportJob.child(directory, "..\\VERA.INI"));
        assertEquals(new File(directory, "ra2md.mix").getCanonicalFile(),
                AssetImportJob.child(directory, "ra2md.mix"));
        boolean symlinkCreated;
        try {
            Files.createSymbolicLink(directory.toPath().resolve("rules.ini"), outside);
            symlinkCreated = true;
        } catch (IOException | UnsupportedOperationException | SecurityException unavailable) {
            // Windows may require a privilege that the contributor does not have.
            symlinkCreated = false;
        }
        if (symlinkCreated) {
            assertThrows(IOException.class, () -> AssetImportJob.child(directory, "rules.ini"));
        }
    }

    @Test public void failedProfileWriteRemovesTheNewCopyAndKeepsTheOldSelection() throws Exception {
        File files = temporary.newFolder("profile");
        Path profile = files.toPath().resolve("VERA.INI");
        byte[] raw = "[MultiPlayer]\nHandle=José\n".getBytes(StandardCharsets.ISO_8859_1);
        Files.write(profile, raw);
        File[] staged = new File[1];
        try (AssetImportJob job = begin()) {
            assertThrows(IOException.class, () -> job.run(files, directory -> directory, directory -> {
                staged[0] = directory;
                assertTrue(directory.isDirectory());
                throw new IOException("read-only profile");
            }));
        }
        assertFalse(staged[0].exists());
        assertArrayEquals(raw, Files.readAllBytes(profile));
    }

    @Test public void failedCopyLeavesTheOldInstallAndRetryHasNoStaleRules() throws Exception {
        File files = temporary.newFolder("files");
        Path oldRules = Files.createDirectory(files.toPath().resolve("old")).resolve("RULESMD.INI");
        write(oldRules, "old rules");
        Path config = files.toPath().resolve("VERA.INI");
        write(config, "old config");
        File[] failedDirectory = new File[1];
        try (AssetImportJob job = begin()) {
            assertThrows(IOException.class, () -> job.run(files, directory -> {
                failedDirectory[0] = directory;
                write(AssetImportJob.child(directory, "RULESMD.INI").toPath(), "stale");
                throw new IOException("copy failed");
            }, directory -> {
                throw new AssertionError("a failed copy must not publish config");
            }));
            assertFalse(failedDirectory[0].exists());
            assertEquals("old config", read(config));
            assertEquals("old rules", read(oldRules));
        }
        try (AssetImportJob retry = begin()) {
            File installed = retry.run(files, directory -> {
                assertFalse(AssetImportJob.child(directory, "RULESMD.INI").exists());
                write(AssetImportJob.child(directory, "ra2md.mix").toPath(), "new assets");
                assertEquals("old config", read(config));
                return directory;
            }, directory -> {
                assertEquals("old config", read(config));
                write(config, "new config");
            });
            assertNotEquals(failedDirectory[0], installed);
            assertFalse(AssetImportJob.child(installed, "RULESMD.INI").exists());
            assertEquals("new assets", read(installed.toPath().resolve("ra2md.mix")));
            assertEquals("new config", read(config));
            assertEquals("old rules", read(oldRules));
        }
    }

    @Test public void cancellationKeepsAdmissionUntilCleanupAndCloseWithoutPublishing() throws Exception {
        File files = temporary.newFolder("files");
        Path config = files.toPath().resolve("VERA.INI");
        write(config, "old config");
        File[] cancelledDirectory = new File[1];
        int[] stopped = new int[1];
        try (AssetImportJob job = begin()) {
            assertThrows(AssetImportJob.Cancelled.class, () -> job.run(files, directory -> {
                cancelledDirectory[0] = directory;
                job.whenCancelled(() -> stopped[0]++);
                write(AssetImportJob.child(directory, "ra2md.mix").toPath(), "partial");
                assertTrue(AssetImportJob.cancelActive());
                assertEquals("a platform wait stops with the import", 1, stopped[0]);
                job.whenCancelled(() -> stopped[0]++);
                assertEquals("a wait that starts after Cancel stops at once", 2, stopped[0]);
                assertBusy();
                job.checkCancelled();
                return directory;
            }, directory -> {
                throw new AssertionError("a cancelled copy must not publish config");
            }));
            assertFalse(cancelledDirectory[0].exists());
            assertEquals("old config", read(config));
            assertBusy();
        }
        try (AssetImportJob retry = begin()) {
            retry.checkCancelled();
        }
    }

    @Test public void theNextImportRemovesAKilledImportsFolderButNoInstallation() throws Exception {
        File files = temporary.newFolder("files");
        String[] staging = new String[1];
        try (AssetImportJob job = begin()) {
            assertThrows(IOException.class, () -> job.run(files, directory -> {
                staging[0] = directory.getName();
                throw new IOException("copy failed");
            }, directory -> {
                throw new AssertionError("a failed copy must not publish config");
            }));
        }
        // A killed import never reaches that cleanup, so its folder stays.
        Path killed = Files.createDirectories(files.toPath().resolve(staging[0]).resolve("Maps"));
        write(killed.resolve("tour.map"), "partial");
        File installed;
        try (AssetImportJob job = begin()) {
            job.removeAbandoned(files);
            assertFalse(Files.exists(killed.getParent()));
            installed = job.run(files, directory -> {
                write(AssetImportJob.child(directory, "ra2md.mix").toPath(), "assets");
                return directory;
            }, directory -> write(files.toPath().resolve("VERA.INI"), "new config"));
        }
        try (AssetImportJob job = begin()) {
            job.removeAbandoned(files);
        }
        assertEquals("assets", read(installed.toPath().resolve("ra2md.mix")));
    }

    @Test public void zipEntriesOutsideTheImportFolderRefuseTheZip() throws Exception {
        File files = temporary.newFolder("files");
        Path config = files.toPath().resolve("VERA.INI");
        write(config, "old config");
        for (String escape : new String[] {"../VERA.INI", "/VERA.INI"}) {
            byte[] archive = zip("ra2md.mix", "assets", "ra2.mix", "assets", escape, "taken over");
            File[] staging = new File[1];
            try (AssetImportJob job = begin()) {
                IOException refused = assertThrows(IOException.class, () -> job.run(files, directory -> {
                    staging[0] = directory;
                    return job.unzip(new ByteArrayInputStream(archive), directory, copied -> {});
                }, directory -> {
                    throw new AssertionError("a ZIP that escapes its folder must not publish config");
                }));
                assertTrue(refused.getMessage(), refused.getMessage().contains(escape));
            }
            assertFalse(staging[0].exists());
            assertEquals("old config", read(config));
        }
    }

    @Test public void zipWithoutTheArchivesIsRefusedBeforePublishing() throws Exception {
        File files = temporary.newFolder("files");
        Path config = files.toPath().resolve("VERA.INI");
        write(config, "old config");
        byte[] archive = zip("RA2/ra2md.mix", "assets", "RA2/rulesmd.ini", "rules");
        File[] staging = new File[1];
        try (AssetImportJob job = begin()) {
            IOException refused = assertThrows(IOException.class, () -> job.run(files, directory -> {
                staging[0] = directory;
                return job.unzip(new ByteArrayInputStream(archive), directory, copied -> {});
            }, directory -> {
                throw new AssertionError("a ZIP without ra2.mix must not publish config");
            }));
            assertEquals("that ZIP has no ra2.mix", refused.getMessage());
        }
        assertFalse(staging[0].exists());
        assertEquals("old config", read(config));
    }

    @Test public void zipWithOneTopFolderPublishesThatFolder() throws Exception {
        File files = temporary.newFolder("files");
        Path config = files.toPath().resolve("VERA.INI");
        // A zipped folder, as macOS writes it: its own top folder, a
        // `__MACOSX` folder beside it and archive names in any case. Zipping
        // the folder above it as well still finds the game.
        for (String above : new String[] {"", "Games/"}) {
            byte[] archive = zip(
                    above + "Yuri's Revenge/", "",
                    above + "Yuri's Revenge/RA2MD.MIX", "expansion",
                    above + "Yuri's Revenge/ra2.mix", "base",
                    above + "Yuri's Revenge/Maps/", "",
                    above + "Yuri's Revenge/Maps/tour.map", "map",
                    "__MACOSX/" + above + "Yuri's Revenge/._ra2.mix", "fork");
            long[] copied = new long[1];
            try (AssetImportJob job = begin()) {
                File installed = job.run(files,
                        directory -> job.unzip(new ByteArrayInputStream(archive), directory,
                                bytes -> copied[0] += bytes),
                        directory -> write(config, "[Paths]\nGameDir=" + directory.getName()));
                assertTrue(installed.toPath().startsWith(files.toPath()));
                assertTrue(installed.toString(), installed.toPath().endsWith(above + "Yuri's Revenge"));
                assertEquals("expansion", read(installed.toPath().resolve("RA2MD.MIX")));
                assertEquals("map", read(installed.toPath().resolve("Maps/tour.map")));
                assertEquals("[Paths]\nGameDir=Yuri's Revenge", read(config));
            }
            assertEquals("expansion".length() + "base".length() + "map".length() + "fork".length(),
                    copied[0]);
        }
    }

    /** The resource pack's two folders, deflated and stored entries mixed. */
    private static final Object[][] PACK = {
        {"Yuri's Revenge/", "", false},
        {"Yuri's Revenge/ra2md.mix", "expansion expansion expansion", true},
        {"Yuri's Revenge/RA2.MIX", "base", true},
        {"Yuri's Revenge/Music/score.opus", "opus", false},
        {"Yuri's Revenge/Movies/intro.webm", "av1", false},
        {"VERA HD/", "", false},
        {"VERA HD/mod.ini", "[Mod]", true},
        {"VERA HD/hd_art/gi.webp", "RIFFwebp", false},
    };

    @Test public void resourcePackInstallsTheGameAndPutsTheHdModInMods() throws Exception {
        // Either folder may come first in the ZIP.
        for (boolean hdFirst : new boolean[] {false, true}) {
            File files = temporary.newFolder();
            write(files.toPath().resolve("VERA.INI"), "old config");
            Object[][] entries = PACK.clone();
            if (hdFirst) java.util.Collections.rotate(java.util.Arrays.asList(entries), 3);
            byte[] archive = mixedZip(entries);
            long[] copied = new long[1];
            try (AssetImportJob job = begin()) {
                File installed = job.run(files,
                        staging -> job.unzipAll(
                                java.util.Collections.singletonList(() -> new ByteArrayInputStream(archive)),
                                staging, bytes -> copied[0] += bytes),
                        game -> write(files.toPath().resolve("VERA.INI"), "[Paths]\nGameDir=" + game.getName()));
                assertTrue(installed.toString(), installed.toPath().endsWith("Yuri's Revenge"));
                assertTrue(job.adoptHdPack(files, installed, new File(files, "Mods")));
                assertEquals("expansion expansion expansion", read(installed.toPath().resolve("ra2md.mix")));
                assertEquals("opus", read(installed.toPath().resolve("Music/score.opus")));
                assertFalse(Files.exists(installed.toPath().resolveSibling("VERA HD")));
            }
            Path hd = files.toPath().resolve("Mods/VERA HD");
            assertEquals("RIFFwebp", read(hd.resolve("hd_art/gi.webp")));
            assertEquals("[Mod]", read(hd.resolve("mod.ini")));
            assertEquals("[Paths]\nGameDir=Yuri's Revenge", read(files.toPath().resolve("VERA.INI")));
            assertEquals(29 + 4 + 4 + 3 + 5 + 8, copied[0]);
            // Mods holds the pack alone: no staging folder stays.
            assertArrayEquals(new String[] {"VERA HD"}, new File(files, "Mods").list());
        }
    }

    @Test public void theOldGameZipAndHdPackPickedTogetherStillInstall() throws Exception {
        File files = temporary.newFolder("files");
        Path oldHd = Files.createDirectories(files.toPath().resolve("Mods/VERA HD"));
        write(oldHd.resolve("old.png"), "old");
        byte[] game = mixedZip(java.util.Arrays.copyOfRange(PACK, 0, 5));
        byte[] hd = mixedZip(java.util.Arrays.copyOfRange(PACK, 5, 8));
        try (AssetImportJob job = begin()) {
            File installed = job.run(files,
                    staging -> job.unzipAll(java.util.Arrays.asList(
                            () -> new ByteArrayInputStream(hd), () -> new ByteArrayInputStream(game)),
                            staging, bytes -> {}),
                    directory -> {});
            assertTrue(job.adoptHdPack(files, installed, new File(files, "Mods")));
        }
        assertFalse(Files.exists(oldHd.resolve("old.png")));
        assertEquals("RIFFwebp", read(oldHd.resolve("hd_art/gi.webp")));
    }

    @Test public void addModTakesOnlyTheHdModFromTheResourcePack() throws Exception {
        File mods = temporary.newFolder("Mods");
        byte[] archive = mixedZip(PACK);
        assertTrue(AssetImportJob.isHdPack("Yuri's Revenge/"));
        assertTrue(AssetImportJob.isHdPack("VERA HD/mod.ini"));
        assertFalse(AssetImportJob.isHdPack("Mod/rules.ini"));
        long[] copied = new long[1];
        try (AssetImportJob job = begin()) {
            job.installHdPack(new ByteArrayInputStream(archive), mods, bytes -> copied[0] += bytes);
        }
        assertArrayEquals(new String[] {"VERA HD"}, mods.list());
        assertEquals("[Mod]", read(mods.toPath().resolve("VERA HD/mod.ini")));
        assertEquals("only the HD mod's bytes are written", 5 + 8, copied[0]);
    }

    /**
     * ZIP64 both ways: a local header whose sizes live in its ZIP64 field, as
     * `zip -fz` and Python's zipfile write them, and an archive of more
     * entries than a plain end record counts (ZipOutputStream then writes the
     * ZIP64 end record). The stream unpacks both; the central directory gives
     * the unpacked total before anything is written.
     */
    @Test public void zip64PacksStreamAndReportTheirUnpackedSize() throws Exception {
        String[] names = {"Yuri's Revenge/ra2md.mix", "Yuri's Revenge/ra2.mix", "VERA HD/hd_art/gi.webp"};
        String[] contents = {"expansion", "base", "RIFFwebp"};
        byte[] local64 = zip64Archive(names, contents);
        Path file = temporary.newFile("local64.zip").toPath();
        Files.write(file, local64);
        try (java.nio.channels.FileChannel channel = java.nio.channels.FileChannel.open(file)) {
            assertEquals(Long.valueOf(9 + 4 + 8), AssetImportJob.unpackedSize(channel));
            assertEquals(Long.valueOf(8), AssetImportJob.unpackedSize(channel, "VERA HD"));
        }
        File files = temporary.newFolder("files");
        try (AssetImportJob job = begin()) {
            File installed = job.run(files,
                    staging -> job.unzip(new ByteArrayInputStream(local64), staging, bytes -> {}),
                    directory -> {});
            assertTrue(job.adoptHdPack(files, installed, new File(files, "Mods")));
            assertEquals("expansion", read(installed.toPath().resolve("ra2md.mix")));
        }
        assertEquals("RIFFwebp", read(files.toPath().resolve("Mods/VERA HD/hd_art/gi.webp")));

        // 70,000 entries, deflated and stored, as the real pack's ~26,000
        // pictures but past ZIP64's count.
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        int count = 70_000;
        try (ZipOutputStream zip = new ZipOutputStream(bytes)) {
            putEntry(zip, "Yuri's Revenge/ra2md.mix", "expansion", true);
            putEntry(zip, "Yuri's Revenge/ra2.mix", "base", false);
            for (int i = 0; i < count; i++) putEntry(zip, "VERA HD/hd_art/" + i + ".webp", "w", i % 2 == 0);
        }
        byte[] many = bytes.toByteArray();
        assertTrue("ZipOutputStream wrote a ZIP64 end record", indexOf(many, new byte[] {0x50, 0x4b, 0x06, 0x06}) >= 0);
        Path manyFile = temporary.newFile("many.zip").toPath();
        Files.write(manyFile, many);
        try (java.nio.channels.FileChannel channel = java.nio.channels.FileChannel.open(manyFile)) {
            assertEquals(Long.valueOf(9 + 4 + count), AssetImportJob.unpackedSize(channel));
        }
        File more = temporary.newFolder("more");
        try (AssetImportJob job = begin()) {
            File installed = job.run(more,
                    staging -> job.unzip(new ByteArrayInputStream(many), staging, b -> {}),
                    directory -> {});
            assertTrue(job.adoptHdPack(more, installed, new File(more, "Mods")));
        }
        assertEquals(count, new File(more, "Mods/VERA HD/hd_art").list().length);
    }

    @Test public void aFileThatIsNotAZipHasNoUnpackedSize() throws Exception {
        Path file = temporary.newFile("notes.txt").toPath();
        write(file, "not a zip at all, just some words for the reader");
        try (java.nio.channels.FileChannel channel = java.nio.channels.FileChannel.open(file)) {
            assertNull(AssetImportJob.unpackedSize(channel));
        }
    }

    @Test public void aFullDeviceIsToldApartFromOtherFailures() {
        assertTrue(AssetImportJob.isStorageFull(
                new IOException("write failed", new IOException("ENOSPC (No space left on device)"))));
        assertFalse(AssetImportJob.isStorageFull(new IOException("EIO (I/O error)")));
    }

    /** A ZIP of `{name, contents, deflated}` rows; a name ending in `/` is a folder. */
    private static byte[] mixedZip(Object[][] entries) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(bytes)) {
            for (Object[] entry : entries) putEntry(zip, (String) entry[0], (String) entry[1], (Boolean) entry[2]);
        }
        return bytes.toByteArray();
    }

    private static void putEntry(ZipOutputStream zip, String name, String contents, boolean deflated)
            throws IOException {
        byte[] data = contents.getBytes(StandardCharsets.UTF_8);
        ZipEntry entry = new ZipEntry(name);
        if (!deflated) {
            // A stored entry carries its size and CRC up front.
            java.util.zip.CRC32 crc = new java.util.zip.CRC32();
            crc.update(data);
            entry.setMethod(ZipEntry.STORED);
            entry.setSize(data.length);
            entry.setCompressedSize(data.length);
            entry.setCrc(crc.getValue());
        }
        zip.putNextEntry(entry);
        zip.write(data);
        zip.closeEntry();
    }

    /**
     * Stored entries whose sizes and offsets all sit in ZIP64 extra fields,
     * with a ZIP64 end record and locator: what `zip -fz` writes.
     */
    private static byte[] zip64Archive(String[] names, String[] contents) {
        java.nio.ByteBuffer out = java.nio.ByteBuffer.allocate(1 << 16).order(java.nio.ByteOrder.LITTLE_ENDIAN);
        long[] offsets = new long[names.length];
        long[] crcs = new long[names.length];
        for (int i = 0; i < names.length; i++) {
            byte[] name = names[i].getBytes(StandardCharsets.UTF_8);
            byte[] data = contents[i].getBytes(StandardCharsets.UTF_8);
            java.util.zip.CRC32 crc = new java.util.zip.CRC32();
            crc.update(data);
            crcs[i] = crc.getValue();
            offsets[i] = out.position();
            out.putInt(0x04034b50).putShort((short) 45).putShort((short) 0x0800).putShort((short) 0)
                    .putShort((short) 0).putShort((short) 0x21).putInt((int) crcs[i])
                    .putInt(-1).putInt(-1).putShort((short) name.length).putShort((short) 20).put(name)
                    .putShort((short) 1).putShort((short) 16).putLong(data.length).putLong(data.length)
                    .put(data);
        }
        long directory = out.position();
        for (int i = 0; i < names.length; i++) {
            byte[] name = names[i].getBytes(StandardCharsets.UTF_8);
            long size = contents[i].getBytes(StandardCharsets.UTF_8).length;
            out.putInt(0x02014b50).putShort((short) 45).putShort((short) 45).putShort((short) 0x0800)
                    .putShort((short) 0).putShort((short) 0).putShort((short) 0x21).putInt((int) crcs[i])
                    .putInt(-1).putInt(-1).putShort((short) name.length).putShort((short) 28)
                    .putShort((short) 0).putShort((short) 0).putShort((short) 0).putInt(0).putInt(-1)
                    .put(name)
                    .putShort((short) 1).putShort((short) 24).putLong(size).putLong(size).putLong(offsets[i]);
        }
        long directorySize = out.position() - directory;
        long end64 = out.position();
        out.putInt(0x06064b50).putLong(44).putShort((short) 45).putShort((short) 45).putInt(0).putInt(0)
                .putLong(names.length).putLong(names.length).putLong(directorySize).putLong(directory);
        out.putInt(0x07064b50).putInt(0).putLong(end64).putInt(1);
        out.putInt(0x06054b50).putShort((short) 0).putShort((short) 0).putShort((short) -1)
                .putShort((short) -1).putInt(-1).putInt(-1).putShort((short) 0);
        return java.util.Arrays.copyOf(out.array(), out.position());
    }

    private static int indexOf(byte[] haystack, byte[] needle) {
        outer:
        for (int i = 0; i + needle.length <= haystack.length; i++) {
            for (int j = 0; j < needle.length; j++) if (haystack[i + j] != needle[j]) continue outer;
            return i;
        }
        return -1;
    }

    // Android's java.nio.file.Files, which these tests compile against, has no
    // readString or writeString.
    private static void write(Path file, String text) throws IOException {
        Files.write(file, text.getBytes(StandardCharsets.UTF_8));
    }

    private static String read(Path file) throws IOException {
        return new String(Files.readAllBytes(file), StandardCharsets.UTF_8);
    }

    /** A ZIP of `name, contents` pairs; a name ending in `/` is a folder. */
    private static byte[] zip(String... entries) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(bytes)) {
            for (int i = 0; i < entries.length; i += 2) {
                zip.putNextEntry(new ZipEntry(entries[i]));
                zip.write(entries[i + 1].getBytes(StandardCharsets.UTF_8));
                zip.closeEntry();
            }
        }
        return bytes.toByteArray();
    }

    private static AssetImportJob begin() {
        AssetImportJob job = AssetImportJob.begin();
        assertNotNull("a completed job must release admission", job);
        return job;
    }

    private static void assertBusy() {
        AssetImportJob unexpected = AssetImportJob.begin();
        if (unexpected != null) unexpected.close();
        assertNull("an active job must keep admission until close", unexpected);
    }
}
