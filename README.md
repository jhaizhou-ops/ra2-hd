# 红警2 高清版（Red Alert 2 HD）

《红色警戒2：尤里的复仇》的爱好者高清重制。全部地形、建筑、单位、特效和界面重画成高清，能在 iPhone、iPad、安卓、鸿蒙、Mac 和 Windows 上玩，手机平板用专门的触控操作。

*A fan-made HD remaster of Red Alert 2: Yuri's Revenge for phones, tablets and computers, built on the VERA20K engine. You need your own copy of the original game. English build notes are in `docs/en`.*

> 本项目与 EA、Westwood 无关，未获其认可。仓库里没有原版游戏文件。请勿用于商业用途。

## 下载资源包

仓库里只有代码。要玩起来，还需要两个资源包，**两个都要**：

<!-- 网盘地址：把下面表格里的「待填」换成 [下载](链接) 提取码 xxxx -->
| 文件 | 大小 | 百度网盘 | 夸克网盘 |
|---|---|---|---|
| `红警2-美术资源包.zip` | 2.73 GB | https://pan.baidu.com/s/14ZZUuK2cAg8wcDeZngoMlg?pwd=g9xi | https://pan.quark.cn/s/ef05c9e58c53 |
| `红警2-游戏资源包.zip` | 655 MB | https://pan.baidu.com/s/14ZZUuK2cAg8wcDeZngoMlg?pwd=g9xi | https://pan.quark.cn/s/ef05c9e58c53 |

- **美术资源包**：我们重画的全部高清画面。
- **游戏资源包**：原版《尤里的复仇》的游戏文件，版权归 EA。自己有正版的，不用下这个包，见下面第 2 步的另一种做法。

## 怎么用

**1. 装好游戏。** 以前装过 App 的直接用；没装过的，按下面「编译」自己编一个。

**2. 在电脑上把两个包合成一个 `RA2-HD.zip`**（需要 Python 3，不用装别的）。下载[合并脚本](tools/hd_pack/merge_packs.py)，和两个包放在同一个文件夹，运行：

```bash
python3 merge_packs.py 红警2-美术资源包.zip 红警2-游戏资源包.zip RA2-HD.zip
```

自己有正版的，下载整个仓库，在仓库目录里运行下面这句，最后得到的文件一样能用：

```bash
python3 -m tools.hd_pack.make_import_zip 红警2-美术资源包.zip "<尤里的复仇文件夹>" RA2-HD.zip
```

**3. 导入。** 把 `RA2-HD.zip` 传到手机或平板上，打开游戏，点「导入游戏文件」，选中它。等进度走完，游戏会自己进主菜单。Mac 上步骤一样。

Windows 版还没做导入界面，先手动摆：把 `RA2-HD.zip` 解开，和程序放成下面这样，再新建一个 `VERA.INI`，写上游戏文件夹的位置。

```
Red Alert 2.exe
VERA.INI
Yuri's Revenge\
Mods\VERA HD\
```

```ini
[Paths]
GameDir=D:/你的文件夹/Yuri's Revenge
```

手机上需要留出大约 8 GB 空间；导入成功后，`RA2-HD.zip` 可以删掉，装好后约占 4 GB。

## 编译

需要 Rust（版本见 `rust-toolchain.toml`）和 Python 3.11 以上。

```bash
# 电脑上直接跑
python3 -m tools.cargo_run -- build --release --no-default-features --bin vera20k

# iPhone 模拟器；真机加 --device --udid <设备号>，签名见 docs/en/ios.md
python3 -m tools.ios_app --install --launch

# 安卓，需要 NDK 和 cargo-ndk
cargo ndk -t arm64-v8a --platform 26 -o android/vera-activity/src/main/jniLibs build --release -p vera20k-android --no-default-features
./android/gradlew -p android :app:clean :app:assembleDebug
```

Mac 正式包用 `python3 -m tools.mac_app`，要有自己的 Developer ID 证书。鸿蒙版见 `docs/en/harmonyos.md`。

**联机**：两台设备要用同一份源码、同样的功能开关编译，否则进不了同一个房间。所以各平台都带 `--no-default-features`。

`tools/` 里和上游发布、桌面启动器有关的脚本依赖已去掉的部分，在这里不能用。

## 和 VERA20K 的关系

引擎来自 [VERA20K](https://github.com/YuriPlanet/vera20k)，作者是 Halvor Nikolai Rusten 和社区贡献者。**本仓库是改动过的版本，不是 VERA20K，也不是它的官方构建**，出了问题请别去找他们。

- 第一个提交是上游 v0.5.4 的源码，去掉了上游专属的标识、启动器、网站和发布流程。
- 第二个提交是我们的全部改动，用 `git show` 就能看到改了什么。

想把自己的改动合回上游，请直接去上游仓库提交。

## 主要改动

| 内容 | 在哪 |
|---|---|
| 读取和绘制高清素材 | `src/render`、`docs/en/hd-art.md` |
| 素材包打包、压缩 | `tools/hd_pack` |
| iPhone、iPad 版和触控界面 | `ios`、`src/ios.rs`、`tools/ios_app.py` |
| 安卓版 | `android` |
| 鸿蒙版 | `ohos` |
| Mac 版打包 | `tools/mac_app.py` |
| 游戏内导入资源包 | `src/util/resource_pack.rs` |
| 简体中文 | `src/i18n` |

## 许可

- 代码：[GPLv3](LICENSE-GPL)，外加上游的附加条款，全文见 [LEGAL.md](LEGAL.md)。分叉请用自己的名字和图标，不要叫 VERA20K。
- 其他组件的许可在 [LICENSES](LICENSES)。
- 美术资源包不在 GPLv3 范围内，只供个人非商业使用。
- 《红色警戒2》及相关素材、商标归 Electronic Arts 所有。

## 致谢

VERA20K 的全体作者。[moongrant](https://github.com/moongrant)（安卓）、[biglawine](https://github.com/biglawine)（鸿蒙）。每一位试玩和反馈的朋友。
