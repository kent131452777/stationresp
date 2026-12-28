# StationResp

StationResp 把地震仪记录的数字计数换算成地面运动。给它一份 FDSN StationXML 和一个或多个波形文件，它会按通道与观测时间找到当时的仪器配置，计算传感器、放大器和数字滤波器的联合响应，输出位移、速度或加速度。也可以只计算响应曲线，或与台站提供的参考曲线逐频比较。

项目提供 MoonBit 库，以及 Windows、Linux、macOS 的 x64 / ARM64 独立命令行程序。下载对应压缩包并解压即可离线运行，无需安装运行时。已有 Node.js 22 或更高版本的用户也可使用单文件 `stationresp.cjs`。两种命令行使用同一份 MoonBit 计算核心。[各平台安装与校验](docs/distribution.md)

下载页同时提供分文件记录、事件窗口、三分量和分段校准示例，包括可供 ObsPy 读取的 SAC 波形。运行下面的命令可取得包含原始记录、台站配置和测试的完整仓库。[GitHub 下载](https://github.com/kent131452777/stationresp/releases/tag/v0.11.0) · [MoonCakes](https://mooncakes.io/docs/kent131452777/stationresp@0.11.0)

```sh
git clone https://github.com/kent131452777/stationresp.git
cd stationresp
node bin/stationresp.cjs --version
```

以下示例使用单文件命令行。独立程序用户将 `node bin/stationresp.cjs` 换为 Windows 的 `./stationresp.exe` 或 macOS/Linux 的 `./stationresp` 即可。

## 用 MoonBit 复算一次真实地震

在上面的仓库目录中，使用 [MoonBit 工具链](https://www.moonbitlang.com/download) 1.0.0-rc3 或更高版本。首次运行用 `moon update` 更新依赖索引。

```sh
moon version --all
moon update
moon run examples/maule --target js
```

[示例源码](examples/maule/main.mbt) 使用由 `moon tool embed` 嵌入的 [EarthScope 台站配置和原始波形](tests/reference/zne/)，计算智利 Maule 地震期间美国 ANMO 台站的水平速度峰值。运行时只需要 MoonBit 和所选后端的运行环境。JS 后端使用 Node.js，也可将 `js` 换成 `wasm-gc`、`wasm` 或 `native`。

| 这三分钟内的观测结果 | 预期值 |
| --- | --- |
| 同步的三分量样点 | 3,600 组 |
| 峰值时刻（UTC） | 2010-02-27T06:54:05.569539000Z |
| 水平合速度 | 约 0.000026130 m/s，即 26.13 µm/s |
| 这一刻的运动方向 | 从真北顺时针约 330.55°，指向西北 |

用自己的数据时，可以在命令行中加 `--format peaks`，直接得到每个连续段的峰值和方位角。[查看命令和波形图](#还原智利-maule-地震在美国台站记录的运动方向)

## 先确认陌生波形能怎样处理

拿到 miniSEED 与 StationXML 后，先用 `inspect-mseed` 查看实际通道、连续时段、采样率和配置匹配结果，无需先选去响应频带。

```sh
node bin/stationresp.cjs inspect-mseed tests/reference/anmo.xml --input tests/reference/anmo.mseed -o inspection.json
```

这份真实 ANMO 记录包含 15 条原始记录、6,000 个样点和一个 20 Hz 连续段。报告保留首末 UTC、配置有效时段，以及问题所在的原始字节偏移。对两站混排、各缺一条记录的示例，程序列出 29 条记录、11,180 个样点、四个连续段，以及 20.45 秒和 20.55 秒两个缺口；随后用 `correct-archive` 可完成所有连续段的校准。配置缺失、采样率不符或重叠数据会集中列出，并以退出码 `2` 返回完整 JSON。[预检用法与字段](docs/inspection.md) · [libmseed / ObsPy 独立核对](tests/reference/inspection/)

## 三支传感器各有一个文件，怎样直接得到地面速度

下载 [multifile-example.zip](https://github.com/kent131452777/stationresp/releases/download/v0.11.0/multifile-example.zip)，把独立程序放到解压后的样例目录里。在该目录运行以下两行。Windows 用户把开头换成 `./stationresp.exe`。

```sh
./stationresp inspect-mseed anmo.xml --input BHZ.mseed --input BH1.mseed --input BH2.mseed -o my-report.json
./stationresp correct-zne anmo.xml --input BHZ.mseed --input BH1.mseed --input BH2.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --band 0.02,0.04,4,8 -o my-zne.csv
```

三份文件共 51 条记录。预检可看到三个连续通道和 10,800 个样点。第二行将各通道按实际采样时间对齐，输出 3,600 行向上、正北、正东速度。可与压缩包里的 `zne.csv` 对照。要导出 SAC，把第二行末尾的 `-o my-zne.csv` 换成 `--format sac -o my-sac`。

同一通道分时段保存的文件也能一起传入。对连续的波形，文件切换处不会重新去均值、加窗或滤波。遇到实际断测，可用 `correct-zne-archive` 取共同连续段。[多文件用法、输入边界与复现实验](docs/multifile.md)

## 还原智利 Maule 地震在美国台站记录的运动方向

2010 年 2 月 27 日 Maule 8.8 级地震发生时，美国 Albuquerque 台站的两支水平传感器 BH1、BH2 分别朝真北顺时针 328° 和 58°，三支仪器的增益各不相同。将台站的原始 miniSEED 文件和当时的 StationXML 一起输入，`correct-zne` 会在三轴共同覆盖的样点上逐轴去响应，再还原向上、正北、正东的地面速度。[USGS 事件记录](https://earthquake.usgs.gov/earthquakes/eventpage/official20100227063411530_30/technical) · [台站文件与独立参考](tests/reference/zne/)

```sh
node bin/stationresp.cjs correct-zne tests/reference/zne/anmo.xml --input tests/reference/zne/anmo.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --from 2010-02-27T06:52:00Z --until 2010-02-27T06:55:00Z --band 0.02,0.04,4,8 -o maule-zne.csv
```

输出 3,600 行，每行包含观测时刻及 `up_m_s,north_m_s,east_m_s`。在这三分钟内，水平速度于 06:54:05.569539 UTC 达到峰值 **26.13 µm/s**，方向为真北顺时针 **330.55°**。直接把 BH1、BH2 的速度当作北和东，会将这个方向读成 2.55°。运行 `python tests/zne_reference.py` 可逐点核对 UTC 和三个物理分量。

只需要峰值时，运行下面的命令即可输出一行 CSV 数据。

```sh
node bin/stationresp.cjs correct-zne tests/reference/zne/anmo.xml --input tests/reference/zne/anmo.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --band 0.02,0.04,4,8 --format peaks
```

程序逐点计算 `√(北向² + 东向²)`，保留最大值所在行的 UTC、北向和东向分量，并给出该段的首末采样时间与样点数。方向指该时刻的地面运动方向，不能用来定位震中。并列峰值取最早的样点，全部为零时方向留空。用 `--unit displacement` 或 `--unit acceleration` 可改算位移或加速度峰值，表头注明 SI 单位。设置 `--context` 时，峰值只在请求窗口内查找。

遇到断测，改用 `correct-zne-archive` 并保留 `--format peaks`，每段输出一行并附带 `segment` 编号。各段独立加窗和校准，断测前后的峰值会随可用波形长度变化。

![Maule 地震在 ANMO 台站的向上、北、东速度波形。虚线标出水平速度峰值，右图红色箭头指向西北。](docs/maule-anmo-zne.png)

## 三支传感器在不同时间断测时，怎样保留可用波形

使用 `correct-zne-archive`。程序按实际采样时刻找出三轴都有数据的连续段。任一轴出现缺口、更换记录源、改变采样率或切换响应配置，三轴就一起分段。每段独立去均值、加窗、去响应并旋转到地理方向。缺测处保持空白，不插值。绘图时请按 `segment` 分组，避免跨缺口连线。

从[下载页](https://github.com/kent131452777/stationresp/releases/tag/v0.11.0)取 `zne-archive-example.zip`，解压后在该目录运行下面的命令。示例使用同一份 Maule 记录，每支传感器各移除一条完整记录，再打乱顺序，以便复现实验。原始台站记录在这三分钟内是连续的。

```sh
./stationresp correct-zne-archive anmo.xml --input gapped.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --band 0.02,0.04,4,8 -o my-segments.csv
```

Windows 下请用 `./stationresp.exe`，将程序放到示例目录或指定程序路径。输出依次为 `segment,time_utc,up_m_s,north_m_s,east_m_s`，四段各有 726、552、884、738 行，合计 **2,900 个共同采样时刻**。也可将最后的 `-o my-segments.csv` 换成 `--format sac -o my-sac`，得到 12 个波形文件。用 `manifest.json` 中的 `segment` 将每组三个文件对应到 CSV 段号。[从源码复现两组实验](tests/reference/zne-archive/)

![三支传感器分别移除一条记录后的共同覆盖范围。浅黄色区间缺少一支传感器的数据，三个方向的速度曲线在此处同时中断。](docs/zne-archive.png)

`--from` 含起点，`--until` 不含终点。三轴必须属于同一台网、台站和位置码，段内采样率和时钟需要匹配。共同段只剩一个样点、频带不可用、记录重叠或仪器方位无效时，整次处理失败，已有结果保持原样。每段两端都会有独立的窗函数和滤波边缘效应。分析连续事件且需要前后真实数据作余量时，使用 `correct-zne --context`。

## 校准一条垂直记录

使用 `correct-mseed` 处理一个通道的一段连续记录。批量档案可使用下文的 `correct-archive`。

下面的例子使用美国新墨西哥州 Albuquerque 台站在 2010 年 2 月 27 日记录的五分钟垂直分量。仓库附有台站配置、原始 miniSEED 档案和独立计算的地面速度。用一条命令即可将 15 条原始记录校准为一段速度波形。

```sh
node bin/stationresp.cjs correct-mseed tests/reference/anmo.xml --input tests/reference/anmo.mseed --band 0.02,0.04,4,8 --unit velocity -o velocity.csv
```

`velocity.csv` 包含通道标识、6,000 个 UTC 样点时间和 `velocity_m_s` 地面速度，绝对峰值约为 **8.72 × 10⁻⁷ m/s**。要逐点比对归档校准结果，可运行 `python tests/mseed_reference.py`。已有 `source_id,time_utc,value` 计数 CSV 的用户可继续使用 `correct-wave`。[样本来源、频带与独立计算步骤](tests/reference/README.md)

从同一档案选取事件窗口时，用 `--from` 指定起点，`--until` 指定排除的终点。下面的命令使用前后各 30 秒真实波形参与加窗和去响应，最终只输出十秒内的 200 个样点。多通道档案可以用 `--id` 指定目标。

```sh
node bin/stationresp.cjs correct-mseed tests/reference/anmo.xml --input tests/reference/anmo.mseed --id IU.ANMO.00.BHZ --from 2010-02-27T06:32:00Z --until 2010-02-27T06:32:10Z --context 30 --band 0.02,0.04,4,8 -o event.csv
```

## 让事件窗口保留前后波形的影响

短窗口的去均值、渐变和频域去响应会受到两端截断影响。`--context SECONDS` 把校准时段向前、向后各扩展指定秒数，完成校准后再按原始 UTC 窗口截取。单通道与三分量均可使用，CSV 和 SAC 保留相同的事件样点。

```sh
node bin/stationresp.cjs correct-zne tests/reference/zne/anmo.xml --input tests/reference/zne/anmo.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --from 2010-02-27T06:53:15Z --until 2010-02-27T06:54:15Z --context 30 --band 0.02,0.04,4,8 --format sac -o event-sac
```

这个例子输出三条各 1,200 点的 SAC 波形，实际校准使用 06:52:45–06:54:45 的连续记录。以三分钟整段校准后截取的同一分钟作为比较，东向速度的均方根差从 **2.028 降到 0.106 µm/s**。图中三支分量均有改善；余量长度仍需结合频带与记录选择。[逐样点独立参考与复现步骤](tests/reference/context/)

![Maule 地震同一分钟的速度与差值。前后各增加 30 秒真实波形后，三个分量更接近整段校准再截取的结果。](docs/event-context.png)

正数余量需要同时提供 `--from`、`--until`。每支输入轴都必须有完整的真实余量；缺测、采样率变化或仪器配置交接会报错。默认 `--context 0` 直接校准选出的时段。SAC 的 `manifest.json` 保存余量秒数和原始事件窗口，便于复现。[时间与处理约定](docs/response.md#事件窗口与真实余量)

## 批量处理有缺测的台站记录

台站中断记录、仪器更换或多个通道混在同一个文件中时，使用 `correct-archive`。程序按原始通道和 UTC 整理记录，在缺测、采样率变化、响应配置交接处分段，每段独立去均值、加窗和校准。CSV 带有 `source_id,segment,time_utc,velocity_m_s`，段号从 1 开始，便于按段绘图和统计。也可以用 `--id` 选取一个通道。

下面的示例把 EarthScope 的 ANMO、COLA 两座台站的原始记录混排，并各移除第 8 条记录，复现两次断测。Python 只用于准备示例文件，日常处理已有档案直接运行第二条命令。

```sh
python tests/archive_reference.py --write-example recordings
node bin/stationresp.cjs correct-archive recordings/stations.xml --input recordings/recordings.mseed --band 0.02,0.04,4,8 -o calibrated.csv
```

两处缺口分别长 20.45 秒、20.55 秒。输出保留全部 **11,180 个有效样点**，分为四段，段内每个 UTC 和速度值均与 libmseed、NumPy 和 seismic-response 的独立计算比对。单条记录内部发生配置交接时，也会在对应采样位置切开。重叠数据、配置缺失、冲突或无法校准的段会报告具体问题，已有输出文件保留原内容。[原始输入、分段结果与复现步骤](tests/reference/archive/)

![ANMO 与 COLA 的独立分段校准。两座台站各有一条原始记录被移除，灰色区域标出复现的缺测区间。](docs/archive-gaps.png)

## 将校准波形交给 ObsPy 分析

在 `correct-mseed`、`correct-archive`、`correct-zne` 或 `correct-zne-archive` 后加上 `--format sac -o 新目录`，即可直接输出 SAC 波形。每个连续段有独立文件，三分量输出 `Z`、`N`、`E`，分别表示向上、真北和正东。文件附有台网、台站、位置码、UTC 与朝向，目录内的 `manifest.json` 记录频带、渐变比例、原始时间边界及导出时间误差。

```sh
node bin/stationresp.cjs correct-zne tests/reference/zne/anmo.xml --input tests/reference/zne/anmo.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --from 2010-02-27T06:52:00Z --until 2010-02-27T06:55:00Z --band 0.02,0.04,4,8 --format sac -o maule-sac
```

在已安装 ObsPy 的 Python 环境中可直接读取并继续滤波、绘图或分析。

```python
from obspy import read
stream = read("maule-sac/*.sac")
print(stream)
# SAC 速度数值单位为 nm/s，转换为 m/s 后继续分析。
for trace in stream:
    trace.data = trace.data.astype("float64") * 1e-9
```

SAC v6 使用单精度波形与时间间隔，按格式约定输出 **nm、nm/s、nm/s²**，单位同时写入头段和清单。CSV 保留双精度 SI 数值与逐点 UTC。真实 ANMO、COLA 和 Maule 记录生成的 24 个 SAC 文件已由 ObsPy 1.5.2 读回，83,940 个样点均与转换后的校准结果一致，最大时钟差为 4.47 微秒。[SAC 导出约定与复验](docs/sac.md)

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

校准命令默认输入为数字计数。若文件里的数值已经是伏特，且 StationXML 声明末级输出为伏特，使用 `--input-unit V`。输出地面速度仍使用 `--unit velocity`。程序会核对响应链两端的单位，以及各级抽取后与通道声明的采样率。

## 在 MoonBit 中使用

在使用方的模块目录运行以下命令，即可从 MoonCakes 安装。公开接口与类型可在包页面查询。[MoonCakes API](https://mooncakes.io/docs/kent131452777/stationresp)

```sh
moon add kent131452777/stationresp
```

在需要调用它的包的 `moon.pkg` 中导入模块。解析一次 StationXML 后，即可为同一份清单选择多段观测。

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

要校准内存中的 miniSEED 字节，可在同一 `moon.pkg` 中另行导入 `"kent131452777/stationresp/mseed" @archive`。结果包含 `source_id`、纳秒精度的 UTC 字符串数组 `times` 和对应的物理量数组 `values`。

```moonbit
let velocity = @archive.calibrate(
  inventory, bytes, { low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 },
  source_id="IU.ANMO.00.BHZ", motion=Velocity,
).unwrap()
```

多文件时给以上函数增加 `extra_inputs=[second_file, third_file]`，每个值是包含完整记录的 `Bytes`。所有校准及预检接口都支持这个参数。[三分量代码](docs/multifile.md#moonbit)

处理多通道或带缺口的归档时，将上例的 `@archive.calibrate` 换为 `@archive.calibrate_archive`，即可得到按原始通道和 UTC 排列的 `Array[CalibratedTrace]`。省略 `source_id` 会处理窗口内所有波形来源，各段保留自己的 `source_id`、`times` 和 `values`。

处理三分量时用 `parse_oriented` 读取安装方位和倾角，再把三个通道交给 `calibrate_zne`。输入顺序可任意排列，结果的 `times`、`up`、`north`、`east` 四个数组逐项对应。

处理断续的三分量档案时，将下面的函数换为 `@archive.calibrate_zne_archive`，即可得到按 UTC 排序的 `Array[ZneTrace]`。同样的参数传给 `@archive.calibrate_zne_archive_sac` 可取得 `Array[SacFile]`，每段三个文件按 Z、N、E 排列。两个分段接口都按共同覆盖范围计算，不接受 `context_seconds`。

```moonbit
let oriented = @station.parse_oriented(xml).unwrap()
let motion = @archive.calibrate_zne(
  oriented, bytes, ["IU.ANMO.00.BHZ", "IU.ANMO.00.BH1", "IU.ANMO.00.BH2"],
  { low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 },
  from="2010-02-27T06:52:00Z", until="2010-02-27T06:55:00Z",
).unwrap()
```

```sh
moon update
moon run examples/response --target js
```

在 `moon.pkg` 中再导入 `"kent131452777/stationresp/rotation"`，即可从这两个同步的分量得到峰值。[可运行的方向计算测试](rotation/README.mbt.md)

```moonbit
let peak = @rotation.horizontal_peak(motion.north[:], motion.east[:]).unwrap()
println(motion.times[peak.index])
println(peak.magnitude)
println(peak.azimuth_deg)
```

## 从源码验证

CI 固定使用 `moonc 1.0.0-rc3+59b6157b9` 及配套标准库。准备 Node.js 22 或更高版本、Python 3.12 和本机 C 编译环境，先执行 `moon update`。下面的命令会重新构建单文件 CLI，运行两个模式的四后端测试，并用仓库中保存的独立参考数据核对输出。

```sh
moon fmt --check
moon check --target all --deny-warn
moon build --target all --deny-warn
moon test --target all --deny-warn
moon test --target all --release --deny-warn
python tests/maule_example.py
node tools/build.cjs
node --test tests/cli.test.cjs tests/bridge.test.cjs
python tests/runtime_cleanup_test.py
python tests/reference_check.py
python tests/waveform_reference.py
python tests/mseed_reference.py
python tests/zne_reference.py
python tests/zne_archive_reference.py
python tests/multifile_reference.py
python tests/archive_reference.py
python tests/sac_reference.py
python tests/context_reference.py
python tests/inspection_reference.py
python tests/install_consumer.py
```

`install_consumer.py` 从打包模块创建独立消费项目，在 JS、Wasm-GC、Wasm、Native 四个后端核对单文件与多文件的一致性、事件余量与 SAC API。独立命令行的六种系统/架构则从压缩包解压后执行相同的科学参考检查；[平台范围与复验](docs/distribution.md#平台验证范围)列出具体环境。

频率响应参考来自 EarthScope 的 evalresp 服务，时域速度由 NumPy 与 seismic-response 独立计算。miniSEED 读取使用 SteimPack，归档样本另由 libmseed 解码核对。[项目许可](LICENSE) · [MoonBit Core 许可](third_party/moonbit-core/LICENSE)和[声明](third_party/moonbit-core/NOTICE) · [SteimPack 许可](third_party/steimpack/LICENSE) · [XML 许可](third_party/xml/LICENSE) · [数据来源与使用条件](tests/reference/README.md)
