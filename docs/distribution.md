# StationResp 独立程序

从 [GitHub Releases](https://github.com/kent131452777/stationresp/releases/latest) 下载符合系统与架构的压缩包，解压即可离线运行，不需要安装 MoonBit、Node.js 或 Python。

| 系统 | 架构 | 文件名结尾 |
| --- | --- | --- |
| Windows | Intel / AMD 64 位 | `windows-x64.zip` |
| Windows | ARM64 | `windows-arm64.zip` |
| Linux（glibc） | x86-64 | `linux-x64.tar.gz` |
| Linux（glibc） | ARM64 | `linux-arm64.tar.gz` |
| macOS | Intel | `macos-x64.tar.gz` |
| macOS | Apple Silicon | `macos-arm64.tar.gz` |

在 PowerShell 中运行 `./stationresp.exe --version`，在 macOS/Linux 终端中运行 `./stationresp --version`。`--help` 列出命令，`--licenses` 显示完整许可证。带空格和中文的路径请使用引号。

下载同一版本的 `multifile-example.zip` 或 `event-context.zip` 并解压后，可按其 README 用真实 Maule 地震记录生成 CSV 和 SAC。把示例中的 `node stationresp.cjs` 换成 `./stationresp.exe` 或 `./stationresp` 即可，其他参数一致。完整实例与公开库用法见 [项目说明](https://github.com/kent131452777/stationresp#readme)。

独立程序包含 Node.js 26.15.0 与 MoonBit 编译的 JavaScript 计算核心。MoonBit 库另行支持 JS、Wasm-GC、Wasm、Native 四个后端。`build-info.json` 记录版本、系统、架构和核心、运行时、可执行文件的 SHA-256；`LICENSES.txt` 包括项目、MoonBit core、XML、SteimPack 及 Node.js 所含第三方组件的许可证。

发布包的 SHA-256 见下载页 `SHA256SUMS`。Windows 可用 `Get-FileHash 文件名 -Algorithm SHA256`，macOS 可用 `shasum -a 256 文件名`，Linux 可用 `sha256sum 文件名` 核对。请解压到一个新目录，避免覆盖已有文件。Unix 压缩包使用 tar 保存执行权限：先运行 `mkdir stationresp-0.10.0`，再运行 `tar -xzf 文件名.tar.gz -C stationresp-0.10.0`，最后 `cd stationresp-0.10.0`。

Windows 程序未做商业代码签名；macOS 程序有本地代码签名，但尚未公证。浏览器下载后可能出现系统来源提示。保留系统保护，通过系统提供的单个应用许可操作运行可信下载，或使用 `stationresp.cjs` 与自行安装的 Node.js 22+。Linux 包使用 glibc，不适用于 Alpine/musl。

Linux 精简镜像还需要系统提供 `libatomic.so.1` 和支持 `GLIBCXX_3.4.25` 的 libstdc++。如果启动时报动态库缺失，Debian/Ubuntu 可执行 `sudo apt-get install libatomic1 libstdc++6`，RHEL 系可执行 `sudo dnf install libatomic libstdc++`。这些是系统基础库；无需安装 Node.js。CI 会列出解压后程序实际链接的动态库并检查缺失项。[上游二进制要求](https://github.com/nodejs/node/blob/v26.15.0/BUILDING.md#official-binary-platforms-and-toolchains)

构建：先按项目说明重建 `bin/stationresp.cjs`，再使用官方 Node.js 26.15.0 运行 `node tools/build-executable.cjs`，最后用 `python tools/package_executable.py dist/对应目录` 打包。构建目录与同名压缩包必须尚不存在。每个平台在对应架构上构建，不进行交叉编译。

## 平台验证范围

自动验证使用 Windows Server 2025 x64、Windows 11 ARM64、Ubuntu 24.04 x64 / ARM64、macOS 15 Intel 和 macOS 26 Apple Silicon。每个任务解压实际发布包，把程序移动到只有一个可执行文件的中文路径，清空其 PATH，核对完整许可证，并运行 CLI 测试与十组真实地震资料参考检查。macOS 额外创建 APFS 与大小写敏感 APFS 卷，检查大小写别名、硬链接、目录链接及 CSV/SAC 输出。GitHub Actions 手动运行时填写 `release_tag`，可对公开下载的压缩包重做这些检查。

同一批压缩包还会在 Windows Server 2022 x64、Ubuntu 22.04 x64 和 ARM64、macOS 26 Intel 上解压复测。这四个环境直接取上一步构建的包或指定版本的公开下载包，另用 Node.js 24 运行单文件脚本的多输入实验。构建检查在 Node.js 22 上运行单文件脚本。手动运行时可将 `macos_arm` 设为 `macos-15`，在另一版 Apple Silicon 环境运行相同检查。填写 `release_tag` 时会验证指定版本的公开发行包。

Apple Silicon 构建在一台执行机上先校验独立程序，再重建并测试 MoonBit 库。其余平台的跨版本复测只等待各自所需的构建任务组。

公开 MoonBit 库在 Windows x64、Linux x64 / ARM64 和 Apple Silicon 上，使用独立消费项目运行 JS、Wasm-GC、Wasm、Native 四个后端。消费项目从打包模块调用响应、miniSEED、连续及分段三分量、事件余量和 SAC 接口，核对真实 Maule 地震记录。当前固定版本的官方 MoonBit macOS 工具链只提供 Apple Silicon 构建；Intel Mac 用户可直接使用本项目的 x64 独立命令行。库消费的操作系统范围与独立命令行的六个平台范围分别验证。[MoonBit 安装入口](https://www.moonbitlang.com/download/)

上游运行时列出的最低要求为 Linux kernel 4.18 / glibc 2.28、Windows 10、macOS 13.5；本项目的实际测试系统见上文，不将上游最低要求等同于逐版本实测。[Node.js 平台说明](https://github.com/nodejs/node/blob/v26.15.0/BUILDING.md#platform-list)
