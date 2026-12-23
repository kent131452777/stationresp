# SAC 波形导出

SAC 文件让去响应后的波形直接进入地震分析软件。`correct-mseed` 导出一条连续通道，`correct-archive` 把各通道和各连续段分别导出，`correct-zne` 导出向上、真北、正东三条地理分量。使用 `--format sac -o 新目录`，原有 CSV 用法仍然默认适用。

```sh
python tests/archive_reference.py --write-example recordings
node bin/stationresp.cjs correct-archive recordings/stations.xml --input recordings/recordings.mseed --band 0.02,0.04,4,8 --format sac -o calibrated-sac
```

这个缺测案例生成四个 `.sac` 文件和 `manifest.json`。文件名由唯一顺序号和经过转义的点分通道名组成，依次按原始源标识及起始 UTC 排列。清单列出每个文件的原始来源、样点数、实际采样率、原始首末 UTC 和最大时间偏差，并保存本次命令的频带、渐变比例、单位、选择范围和 `processing.context_seconds` 余量秒数。全部文件在临时目录内写完后再提交输出目录，已存在的目标会报错。

`correct-zne-archive` 为每个共同连续段写出 Z、N、E 三个文件。清单的 `files[].segment` 从 1 开始递增，与 CSV 的段号一致。按 `segment` 取出三个文件即可分析同一时段的地理分量。用 `python tests/zne_archive_reference.py --obspy` 可核对[两个断测示例](../tests/reference/zne-archive/)的 18 个 SAC 文件和 18,348 个速度值。

导出连续事件片段时，`correct-mseed` 和 `correct-zne` 可加 `--from`、`--until`、`--context 30`。去响应使用前后各 30 秒真实波形，SAC 只保存原始选择区间，`NPTS`、参考时刻、`B`、`E` 和清单的首末时间都以截取后的数据为准。[事件窗口](response.md#事件窗口与真实余量)

重复 `--input` 时，`manifest.json` 的 `processing.inputs` 与[预检报告](inspection.md#追溯到具体文件)采用相同的编号、文件名、偏移和长度。它列出本次提交的全部波形文件，包括时间窗口之外的输入。每个 SAC 文件对应的实际通道与起止时间见 `files`。

## 数值和头段

输出采用小端 SAC v6，`IFTYPE=ITIME`、`LEVEN=true`，波形为 IEEE binary32。SAC 的 `IDISP`、`IVEL`、`IACC` 分别对应纳米、纳米每秒、纳米每二次方秒，输入 SI 值乘以 10⁹ 后舍入为单精度。`IDEP`、`KUSER0` 与清单中的 `unit` 一起标明物理量。导出数据的最小值、最大值和均值写入 `DEPMIN`、`DEPMAX`、`DEPMEN`。[SAC 文件格式与头段定义](https://ds.iris.edu/files/sac-manual/manual/file_format.html)

单通道和分段导出沿用 StationXML 的台网、台站、位置及通道名。已提供的方位角写入 `CMPAZ`，倾角加 90° 后写入从向上方向量起的 `CMPINC`。三分量文件的通道名为 `Z`、`N`、`E`，其方位角/入射角分别是 0°/0°、0°/90°、90°/90°。它们共用按点分通道名排序第一支输入轴的参考时钟，与 CSV 三分量一致。未采集的台站坐标、事件位置和拾取时刻保留 SAC 未定义值。

SAC 头段标识最多容纳八个可打印 ASCII 字符。空位置码可以正常导出，过长或无法表示的标识会报告错误。非物理量 `native`、数值转为 binary32 后发生无穷或非零值下溢至零时，导出失败。

## 时间精度

头段的年、序日及毫秒参考时刻取自首样点，毫秒以下余量保存在 `B`。`DELTA` 使用实际校准频率的倒数，`E` 表示最后样点相对参考时刻的偏移。SAC v6 的单一时钟不能逐条保存原始 miniSEED 时钟的微小抖动，因此清单报告每个文件所有样点与原 UTC 标签的最大差。若偏差超过一个采样间隔的 5%，导出失败。

本次真实数据最大差为 4.469625 微秒，主要来自 20 Hz 间隔 0.05 秒写为单精度后随记录长度累积的偏差。分析需要逐点 UTC 或双精度 SI 值时使用默认 CSV。常用 SAC UTC 读取器不能表达插入闰秒，因此包含或跨越闰秒的区间使用 CSV。每次校准的缺测和配置交接仍由现有分段规则决定。

## MoonBit 接口

导入 `kent131452777/stationresp/mseed` 后使用 `calibrate_sac(oriented, bytes, band, split=true)` 可一次完成分段、校准和编码。省略 `split` 时要求单一连续通道。三分量使用 `calibrate_zne_sac(oriented, bytes, sources, band)`，返回顺序为 Z、N、E。需要分段时调用 `calibrate_zne_archive_sac(oriented, bytes, sources, band)`，按 UTC 先后返回每段的 Z、N、E 三个文件，分段接口不接受 `context_seconds`。`oriented` 由主包的 `parse_oriented` 得到。三个接口的返回值均为 `Result[Array[SacFile], String]`，文件字节由调用方保存。

已有物理量数组时，可单独导入 `kent131452777/stationresp/sac`，调用 `encode(header, times, values, motion)`。`Header` 包含台网、台站、位置、通道、实际采样率，以及可选的 `azimuth` 和 `dip`。`values` 使用 SI 单位，返回的 `Encoded` 包含 `data` 和 `max_time_error_seconds`。

## 真实文件读回

普通离线验证只需 Python 标准库。它对 ANMO 单通道、ANMO/COLA 四个缺测段和 Maule 三分量分别生成位移、速度、加速度，逐点核对 SAC 数值、UTC、NSLC、单位、统计量和方向。校准本身另由现有的 NumPy、seismic-response、libmseed 与三轴独立参考验证。

```sh
python tests/sac_reference.py
python -m pip install obspy==1.5.2
python tests/sac_reference.py --obspy
```

第二次运行由 ObsPy 实际读取全部 24 个文件、83,940 个样点，同时调用其采样间隔、逻辑值、枚举与参考时刻检查。统计量另以高精度求和核对，避免近零均值在单精度累加中的消减误差。使用 `--keep 新目录` 可保留所有输出供进一步分析。

带余量的事件片段另由 `python tests/context_reference.py --obspy` 验证：8 个 SAC 文件、7,605 个速度样点，包含 Maule 三分量、ANMO 单通道和带微秒时钟偏移的 COLA 记录。截取后的 SAC 时钟与原 UTC 最大差为 0.894 微秒；CSV 保留逐样点纳秒时间。
