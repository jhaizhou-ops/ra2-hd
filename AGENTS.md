# 给代码助手

- 这是 VERA20K v0.5.4 的改动版，用自己的名字；玩家能看到的地方不要出现 VERA20K。版权和许可声明（`LEGAL.md`、`LICENSE-GPL`、`LICENSES`、源码里的署名）必须保留。
- 编译和测试走 `python3 -m tools.cargo_run -- <cargo 参数>`。日常用默认的 dev/test 配置，出包才用 `--release --no-default-features`。
- 模拟逻辑（`src/sim`）必须确定：同一份源码在各平台、各线程数下结果一致。
- 不提交原版游戏文件、密钥、设备号。
