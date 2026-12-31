# 参与

欢迎提 issue 和 PR。

- 和高清素材、触控、手机平板版、导入有关的改动提到这里；引擎本身的规则和修复，请提到上游 [VERA20K](https://github.com/YuriPlanet/vera20k)。
- 不要提交原版游戏文件、解包出来的素材或任何密钥。
- 改了 `src/` 会改变联机版本号，各平台要用同一份源码一起重编。
- 提 PR 前跑相关的测试：`python3 -m tools.cargo_run -- test -p <包名>`。有些测试需要 `RUST_MIN_STACK=16777216`。
