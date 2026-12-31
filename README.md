# 红警2 高清版（Red Alert 2 HD）

《红色警戒2：尤里的复仇》的爱好者高清重制。全部地形、建筑、单位、特效和界面重画成高清，能在 iPhone、iPad、安卓、鸿蒙、Mac 和 Windows 上玩，手机平板用专门的触控操作。

*A fan-made HD remaster of Red Alert 2: Yuri's Revenge for phones, tablets and computers, built on the VERA20K engine. You need your own copy of the original game. English build notes are in `docs/en`.*

> 本项目与 EA、Westwood 无关，未获其认可。仓库里没有原版游戏文件。请勿用于商业用途。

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

## 要准备的文件

代码之外还要两样东西：

1. **美术资源包**：我们重画的高清素材。下载地址：待补。
2. **原版游戏文件**：《尤里的复仇》完整的游戏文件夹，里面有 `ra2.mix` 和 `ra2md.mix`。请用自己买的正版（Steam、EA App 都有）。

用下面的命令合成一个 `RA2-HD.zip`，游戏第一次打开时导入它：

```bash
python3 -m tools.hd_pack.make_import_zip 红警2-美术资源包.zip "<尤里的复仇文件夹>" RA2-HD.zip
```

脚本会从你自己的游戏里取出调色板和 `artmd.ini`，加上本项目的图片设置，再和美术包、游戏文件一起打包。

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

## 许可

- 代码：[GPLv3](LICENSE-GPL)，外加上游的附加条款，全文见 [LEGAL.md](LEGAL.md)。分叉请用自己的名字和图标，不要叫 VERA20K。
- 其他组件的许可在 [LICENSES](LICENSES)。
- 美术资源包不在 GPLv3 范围内，只供个人非商业使用。
- 《红色警戒2》及相关素材、商标归 Electronic Arts 所有。

## 致谢

VERA20K 的全体作者。[moongrant](https://github.com/moongrant)（安卓）、[biglawine](https://github.com/biglawine)（鸿蒙）。每一位试玩和反馈的朋友。
