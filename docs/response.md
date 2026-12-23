# 响应与数据约定

## StationXML、通道与时间

`parse` 读取 FDSN StationXML 1.x 中的台网、台站、通道、有效时段、灵敏度和响应级。一个四段通道标识由台网、台站、位置和分量组成。空位置保留两个相邻的点，如 `XX.LAB..BHZ`。命令行也接受 `FDSN:IU_ANMO_00_B_H_Z` 形式的源标识，具有扩展分量的通道可按 XML 声明的完整 `sourceID` 选择。[FDSN 源标识规范](https://docs.fdsn.org/projects/source-identifiers/en/latest/) · [StationXML 元素参考](https://docs.fdsn.org/projects/stationxml/en/latest/reference.html)

给出 UTC 时刻或带偏移的 ISO 时间，如 `2010-02-27T07:30:00+01:00`。只写日期按 UTC 零点处理。匹配时同时检查台网、台站和通道的有效期。旧配置的结束与新配置的开始恰好同一刻时采用新配置。若两份配置在一段时间内都有效，返回冲突。校准整段波形时，所有样点必须共用一份配置。

## 从响应级到复数曲线

`evaluate` 生成频域正向响应 H(f)，约定输入物理量乘以 H(f) 得到记录值，频率单位为 Hz。支持拉普拉斯域极点零点（弧度每秒或 Hz）、数字极点零点、模拟或数字分子/分母系数、不同对称性的 FIR、仅含增益的级和表列响应。级按序号级联，并处理增益参考频率、抽取输入采样率和时延校正。表列响应在已给频率范围内对幅值和展开相位插值。[FDSN 响应说明](https://docs.fdsn.org/projects/stationxml/en/latest/response.html) · [EarthScope evalresp](https://github.com/EarthScope/evalresp)

`Native` 使用原输入单位。`Displacement`、`Velocity` 和 `Acceleration` 返回每米、每米每秒或每米每二次方秒对应的输出，转换使用复频率因子，同时改变幅值和相位。MoonBit 的 `evaluate` 默认 `Native`，命令行默认 `velocity`。非运动量输入可使用原单位求响应。单独的总灵敏度只描述一个参考值，计算频率曲线需要各级响应。多项式传感器的响应取决于工作点，超出本库的线性模型时会报告具体级号。

有总灵敏度声明时，它的输入和输出单位须分别与响应链的首末单位一致，包括米与纳米之间的比例。含抽取信息的级须满足“输入采样率 ÷ 抽取因子 = 下一个抽取级的输入采样率”，末级的输出采样率须与通道声明相符。校准命令还会把记录值的单位与仪器输出核对。默认是 `counts`，实测输入为伏特时可指定 `--input-unit V`。在 MoonBit 中调用 `calibrate_trace` 或 `@archive.calibrate` 时使用 `recorded_unit="V"`。

## 比对与频谱校正

`check` 逐行使用参考表给出的频率，报告计算幅值、参考幅值、绝对幅值差与相位差。幅值通过条件为 `abs(actual - reference) <= atol + rtol * reference`，相位误差按最短圆周距离计算。默认 `--rtol 0.0001 --atol 0 --phase-tol 0.01`，相位容差单位为度。当幅值恰为零时，相位无定义。FAP 空白分列文件可包含以 `#` 起始的注释行，CSV 可以直接取自 `eval`。

`correct-spectrum` 逐频率计算 X(f)/H(f)。输入需要保留相位，以 `real,imaginary` 表示离散傅里叶系数；输出保持同一频率和傅里叶归一化。响应为零的频点不能恢复，命令会报告其频率。若需要通过频带控制时域校准，使用 `correct-wave`。

## 波形校准

`correct-wave` 一次处理一个通道的一段规则采样记录。输入必须有 `source_id,time_utc,value` 三列，支持任意列顺序及额外列。数字时间按 UTC 解析，输出保留原始字符串。采样时刻与首样点建立的时间网格比较；跳样、重复和跨仪器配置的记录会指出错误，使用方可将这些记录切段后分别校准。

四个频率 `--band F1,F2,F3,F4` 应当满足 `0 ≤ F1 < F2 ≤ F3 < F4 ≤ 采样率/2`。区间 F2 至 F3 内完整保留信号，两端在过渡带内按余弦逐渐衰减。先减均值、两端加窗，再补零到至少两倍记录长度的二次幂，进行实序列的频域反卷积。直流和奈奎斯特频点置零。逆变换保留原样点个数。默认每端渐变比例为 0.05，可用 `--taper` 调整。选择频带时请结合目标信号、仪器带宽和可用记录长度。

输出列随物理量分别为 `displacement_m`、`velocity_m_s`、`acceleration_m_s2` 和 `native_value`。仓库中的独立参考记录给出了使用频带、每个 UTC 样点的速度和允许误差。[五分钟真实波形](../tests/reference/README.md#five-minutes-of-ground-velocity)

## 从 miniSEED 取一段波形

[多个文件](multifile.md)可按任意顺序传入，记录头和载荷必须完整落在同一个文件内。程序将选中的记录按来源和实际 UTC 组织，连续段与 FFT 窗口跨文件计算。

`correct-mseed` 接受 miniSEED 2、3 或两种记录混排的档案。它读取 Steim 压缩整数、未压缩数字样本和 IEEE 浮点样本；校准时，输入数值应当使用所选仪器响应末级的输出单位。一个档案可以包含多个来源。选择的时间窗内有多个波形来源时，命令列出它们的标识，可用 `--id` 指定一个。[miniSEED 3 记录定义](https://docs.fdsn.org/projects/miniseed3/en/latest/definition.html)

时间窗以每个样点的 UTC 时刻判断，包含 `--from`，排除 `--until`。可省略任一时间边界。选中的记录按时间排列，用记录头的采样率计算样点时间和反卷积。StationXML 标称采样率与旧格式单精度数的舍入差可以共存。每个记录独立保留它的起点，连接处按记录头的时间分辨率检查。旧格式固定头分辨率为 100 微秒，有 1001 扩展块时为 1 微秒。时钟校正可跨 UTC 闰秒。遇到缺样、重复采样或跨越响应配置的记录时，可按独立连续时段分别处理。损坏或截断的记录会报告字节位置。

去均值、渐变和反卷积在选出的整段上进行。仓库的 ANMO 和 COLA 测试保留了真实归档，COLA 的多个记录边界带有一微秒的时钟偏差。[原始波形、历元与独立对照](../tests/reference/README.md)

## 事件窗口与真实余量

`correct-mseed` 和 `correct-zne` 接受 `--context SECONDS`。默认值为 0，此时直接校准选择区间。正数需要同时指定 `--from`、`--until` 且起点早于终点。先选择 `[from − context, until + context)` 内的真实样点，完成去均值、渐变、去响应及三轴还原，再保留 `[from, until)` 内的输出样点。CSV、SAC 使用相同的截取结果；SAC 时间头段以截取后的首样点为基准。

余量可以是小数秒，按最近的纳秒取整，取整后的时长必须至少为 1 纳秒并可用有符号 64 位纳秒表示；扩展后的 UTC 必须在公元 0001 至 9999 年内。时间运算沿用闰秒表。输出窗口即使只包含一个样点，也可使用较长的真实区间完成校准。

完整覆盖按首尾所属记录的原始采样网格判断：首样点之前的采样位置早于扩展起点，末样点之后的采样位置达到或超过扩展终点。每支输入轴都必须满足，不足时报告所需区间与实际样点边界。这也保留了 3 Hz 等非整数纳秒周期在首尾的取整相位。扩展区间内的缺测、重叠、采样率变化和响应配置交接仍会报错。三轴用共同样点校准，输出 UTC 沿用按通道名排序第一支轴的实际时钟。

`--context` 用于已有连续记录中的事件片段，`correct-archive` 继续按独立连续段处理。MoonBit 的 `calibrate`、`calibrate_zne`、`calibrate_sac`、`calibrate_zne_sac` 均提供可选参数 `context_seconds=30.0`；`calibrate_sac` 的 `split=true` 与正数余量不能同时使用。

Maule 示例保留相同的 1,200 个输出时刻，对比直接处理一分钟、前后各加 30 秒，以及处理完整三分钟后截取的结果。`python examples/context/plot.py event-context.png` 重画对照图并打印三个分量的均方根差。这个比较反映处理窗口的影响，30 秒是该示例的设置；实际使用时可增加余量并比较事件内结果是否稳定。[独立计算、原始记录与纳秒窗口验证](../tests/reference/context/) · [SAC TRANSFER 的渐变与反卷积说明](https://ds.iris.edu/files/sac-manual/commands/transfer.html)

## 多通道与分段校准

`correct-archive` 和库函数 `mseed.calibrate_archive` 接受同一批 miniSEED 2/3 记录与 StationXML 清单。省略 `--id` 时处理时间窗内所有数字波形来源，指定后按该来源筛选。结果按记录头内的源标识升序、段起始 UTC 升序排列。命令输出 `source_id,segment,time_utc` 与所选物理量列，`segment` 是全结果内从 1 开始的段号。MoonBit 返回 `Array[CalibratedTrace]`，每个元素是一段。

记录之间的正向缺口、采样率变化和有效配置变化都会开始新段。配置选择同时考虑台网、台站、通道的有效期。配置交接发生在记录内部时，按样点实际 UTC 拆分；旧配置结束和新配置开始同一刻时，该刻样点采用新配置。每段独立去均值、加窗并反卷积。因此缺测附近的校准值取决于各连续段，绘图时应按段分别连线。

记录重叠、重复、无法匹配的配置或不明确的配置归属均报错。所有选中的样点都必须成功校准，包括不足两个样点的孤立段、采样率与配置不匹配、或所选频带无法提供 Fourier 频点的情况。任何一段失败时，命令返回退出码 1，保留已有输出文件内容。处理批量数据仍按各台站的仪器带宽、采样率和记录长度选择 `--band`。需要各传感器的独立结果时使用 `correct-archive`。需要三轴共同覆盖的地理分量时使用 `correct-zne-archive`。[两站原始记录与独立验证](../tests/reference/archive/)

## 三分量地面运动

用 `correct-zne` 处理共同测量同一处地面运动的三个传感器轴。程序核对台网、台站与位置码。`--channels` 接受三个不同的通道标识，用逗号分开，可使用点分通道名或完整源标识。输出每行给出 `time_utc` 和向上、真北、正东三个值，可通过 `--unit displacement|velocity|acceleration` 选择米、米每秒或米每二次方秒。默认输入为数字计数，三个输入均为伏特时可以指定 `--input-unit V`。

程序先按各轴记录时钟和指定的半开 UTC 窗口取共同覆盖范围，再对同一批样点逐轴去均值、加窗并移除各自的响应。三轴的头尾可以不齐，任一轴在共同段内缺样、重复、时钟失配或跨越仪器配置都会报告错误。按点分通道名排序第一支传感器提供参考时标，每个样点保留该轴实际记录的 UTC。其他两轴与参考时标的偏差各自最多为 2 微秒，且不超过一个采样间隔的 5%。交换输入排列可得到相同结果。需要重采样的记录可先对齐到同一采样网格。

`correct-zne-archive` 在上述时钟和方位规则下逐段处理。程序按记录源及有效配置整理三轴样点，再按 UTC 求取共同连续时段。如果一个记录源在配置中转交给另一台站，点分通道选择只保留属于目标台站的部分。共同覆盖范围内有记录却找不到有效配置时会报错。各轴记录长度可以不同，每次记录切换都核对对应采样率。每段都有独立的均值、渐变和 Fourier 变换，只有三轴均有观测的样点才参与计算。CSV 的 `segment` 从 1 开始，遇到孤立的共同样点或无法校准的短段时不会输出部分结果。[分段三分量实验](../tests/reference/zne-archive/)

对每个样点，仪器读数等于地面运动在三个安装轴上的投影。StationXML 方位角从真北顺时针量起，倾角从水平面向下为正。按向上、北、东排列，一支轴的方向余弦为 `(−sin(dip), cos(dip) cos(azimuth), cos(dip) sin(azimuth))`。程序以三支轴为矩阵的行，求解地理分量，可处理倾斜、反向及非正交安装。垂直轴只需倾角为 ±90°，其他轴需要两个角度。方向矩阵行列式的绝对值须大于 10⁻⁶，三个轴接近共面时无法可靠恢复第三个方向。[FDSN 方位与倾角定义](https://docs.fdsn.org/projects/stationxml/en/latest/reference.html#azimuth) · [ObsPy 三分量旋转](https://docs.obspy.org/packages/autogen/obspy.signal.rotate.rotate2zne.html)

绘制仓库中的真实示例时，安装 Matplotlib 后运行 `python examples/maule/plot.py maule.png`。脚本直接读取已构建命令行输出的速度，三幅时间序列使用同一纵轴刻度，右图表示水平速度矢量随时间的轨迹。[真实档案与独立验证](../tests/reference/zne/)
