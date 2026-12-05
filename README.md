# StationResp

StationResp 把地震仪记录的数字计数换算成地面运动。给它一份 FDSN StationXML 和一段观测记录，它会按通道与观测时间找到当时的仪器配置，计算传感器、放大器和数字滤波器的联合响应，输出位移、速度或加速度。也可以只计算响应曲线，或与台站提供的参考曲线逐频比较。

项目提供 MoonBit 库和单文件命令行。命令行已包含同一份 MoonBit 计算核心，使用 Node.js 22 或更高版本即可离线运行。

```sh
git clone https://github.com/kent131452777/stationresp.git
cd stationresp
node bin/stationresp.cjs --version
```

## 从一段真实记录开始

下面的例子使用美国新墨西哥州 Albuquerque 台站在 2010 年 2 月 27 日记录的五分钟垂直分量。仓库附有整数计数、台站配置和独立计算的地面速度。用 Python 3.9 或更高版本将计数导出成 CSV，再运行校准命令。

```sh
python tests/waveform_reference.py --write-counts counts.csv
node bin/stationresp.cjs correct-wave tests/reference/anmo.xml --input counts.csv --band 0.02,0.04,4,8 --unit velocity -o velocity.csv
```

`velocity.csv` 保留输入的通道标识和 6,000 个 UTC 时间戳，第三列 `velocity_m_s` 为地面速度，绝对峰值约为 **8.72 × 10⁻⁷ m/s**。要逐样本核对这次转换，可运行 `python tests/waveform_reference.py`。自有数据使用相同的三列表头 `source_id,time_utc,value`，也可直接接入 SteimPack 导出的样本。[样本来源、频带与独立计算步骤](tests/reference/README.md)

## 查台站、算响应、查差异

```sh
node bin/stationresp.cjs list tests/reference/anmo-epochs.xml
node bin/stationresp.cjs describe tests/reference/cola.xml --id IU.COLA.00.BHZ --time 2010-02-27T06:30:00Z
node bin/stationresp.cjs eval tests/reference/anmo.xml --id IU.ANMO.00.BHZ --time 2010-02-27T06:30:00Z --frequencies 0.01,0.1,1 --unit velocity
node bin/stationresp.cjs check tests/reference/cola.xml --id IU.COLA.00.BHZ --time 2010-02-27T06:30:00Z --input tests/reference/cola-velocity.fap
```

- `list` 列出通道、配置时段、采样率与响应级数。`describe` 展开该时刻的级类型、单位和增益。ANMO 在 2008 年 6 月 30 日 20:00 UTC 更换仪器，0.1 Hz 的速度响应由约 9.40 × 10⁸ 变为 3.78 × 10⁹ counts/(m/s)。
- `eval` 输出复数响应、幅值和相位，可用 `--logspace 0.0001,9,31` 指定等比频率。ANMO 在上例的 1 Hz 处约为 3.826 × 10⁹ counts/(m/s)，相位约 −18.368°。
- `check` 接收 EarthScope 三列 FAP 或含 `frequency_hz,amplitude,phase_deg` 的 CSV，输出逐频误差和通过标记。相位按 360° 周期比较。退出码 0 表示全部通过，2 表示存在超差，1 表示输入或计算错误。
- `correct-spectrum` 接收列名为 `frequency_hz,real,imaginary` 的计数频谱，在每个频率上执行复数除法。可通过 `--unit displacement|velocity|acceleration|native` 指定输出单位。

查看所有参数可运行 `node bin/stationresp.cjs --help`。CSV 默认发往标准输出，`-o 文件名` 可直接保存。命令参数和 CSV 格式详见[响应与数据约定](docs/response.md)。

## 在 MoonBit 中使用

模块名为 `kent131452777/stationresp`。从源码集成时，可在两个项目的父目录运行 `moon work init stationresp your-app`，其中 `your-app` 为使用方的模块目录。在它的 `moon.mod` 的 `import` 中加入 `"kent131452777/stationresp@0.1.0"`，再按下面的方式从 `moon.pkg` 导入。解析一次 StationXML 后，即可为同一份清单选择多段观测。

```moonbit
import {
  "kent131452777/stationresp" @station,
}
```

```moonbit
let inventory = @station.parse(xml).unwrap()
let channel = @station.select(inventory, "IU.ANMO.00.BHZ", "2010-02-27T06:30:00Z").unwrap()
let curve = @station.evaluate(channel, [0.01, 0.1, 1.0], motion=Velocity).unwrap()
```

`curve` 中每项都有 `frequency`、`re`、`im`，可调用 `amplitude()` 与 `phase_deg()`。库函数用 `Result` 返回输入和数值错误。完整的可运行示例使用一个能手算验证的单极点传感器。[MoonBit 示例](examples/response/main.mbt)

```sh
moon update
moon run examples/response --target js
```

源码使用 MoonBit 1.0.0-rc1。修改 MoonBit 核心后，下列命令重新生成单文件 CLI 并运行离线验证。

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
node tools/build.cjs
node --test tests/cli.test.cjs
python tests/reference_check.py
python tests/waveform_reference.py
python tests/install_consumer.py
```

频率响应参考来自 EarthScope 的 evalresp 服务，时域速度由 NumPy 与 seismic-response 独立计算。核心代码遵循 MIT 许可证。XML 依赖与样本分别保留原许可和出处。[项目许可](LICENSE) · [XML 许可](third_party/xml/LICENSE) · [数据来源与使用条件](tests/reference/README.md)
