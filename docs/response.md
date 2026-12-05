# 响应与数据约定

## StationXML、通道与时间

`parse` 读取 FDSN StationXML 1.x 中的台网、台站、通道、有效时段、灵敏度和响应级。一个四段通道标识由台网、台站、位置和分量组成。空位置保留两个相邻的点，如 `XX.LAB..BHZ`。命令行也接受 `FDSN:IU_ANMO_00_B_H_Z` 形式的源标识，具有扩展分量的通道可按 XML 声明的完整 `sourceID` 选择。[FDSN 源标识规范](https://docs.fdsn.org/projects/source-identifiers/en/latest/) · [StationXML 元素参考](https://docs.fdsn.org/projects/stationxml/en/latest/reference.html)

给出 UTC 时刻或带偏移的 ISO 时间，如 `2010-02-27T07:30:00+01:00`。只写日期按 UTC 零点处理。匹配时同时检查台网、台站和通道的有效期。旧配置的结束与新配置的开始恰好同一刻时采用新配置。若两份配置在一段时间内都有效，返回冲突。校准整段波形时，所有样点必须共用一份配置。

## 从响应级到复数曲线

`evaluate` 生成频域正向响应 H(f)，约定输入物理量乘以 H(f) 得到记录值，频率单位为 Hz。支持拉普拉斯域极点零点（弧度每秒或 Hz）、数字极点零点、模拟或数字分子/分母系数、不同对称性的 FIR、仅含增益的级和表列响应。级按序号级联，并处理增益参考频率、抽取输入采样率和时延校正。表列响应在已给频率范围内对幅值和展开相位插值。[FDSN 响应说明](https://docs.fdsn.org/projects/stationxml/en/latest/response.html) · [EarthScope evalresp](https://github.com/EarthScope/evalresp)

`Native` 使用原输入单位。`Displacement`、`Velocity` 和 `Acceleration` 返回每米、每米每秒或每米每二次方秒对应的输出，转换使用复频率因子，同时改变幅值和相位。MoonBit 的 `evaluate` 默认 `Native`，命令行默认 `velocity`。非运动量输入可使用原单位求响应。单独的总灵敏度只描述一个参考值，计算频率曲线需要各级响应。多项式传感器的响应取决于工作点，超出本库的线性模型时会报告具体级号。

## 比对与频谱校正

`check` 逐行使用参考表给出的频率，报告计算幅值、参考幅值、绝对幅值差与相位差。幅值通过条件为 `abs(actual - reference) <= atol + rtol * reference`，相位误差按最短圆周距离计算。默认 `--rtol 0.0001 --atol 0 --phase-tol 0.01`，相位容差单位为度。当幅值恰为零时，相位无定义。FAP 空白分列文件可包含以 `#` 起始的注释行，CSV 可以直接取自 `eval`。

`correct-spectrum` 逐频率计算 X(f)/H(f)。输入需要保留相位，以 `real,imaginary` 表示离散傅里叶系数；输出保持同一频率和傅里叶归一化。响应为零的频点不能恢复，命令会报告其频率。若需要通过频带控制时域校准，使用 `correct-wave`。

## 波形校准

`correct-wave` 一次处理一个通道的一段规则采样记录。输入必须有 `source_id,time_utc,value` 三列，支持任意列顺序及额外列。数字时间按 UTC 解析，输出保留原始字符串。采样时刻与首样点建立的时间网格比较；跳样、重复和跨仪器配置的记录会指出错误，使用方可将这些记录切段后分别校准。

四个频率 `--band F1,F2,F3,F4` 应当满足 `0 ≤ F1 < F2 ≤ F3 < F4 ≤ 采样率/2`。区间 F2 至 F3 内完整保留信号，两端在过渡带内按余弦逐渐衰减。先减均值、两端加窗，再补零到至少两倍记录长度的二次幂，进行实序列的频域反卷积。直流和奈奎斯特频点置零。逆变换保留原样点个数。默认每端渐变比例为 0.05，可用 `--taper` 调整。选择频带时请结合目标信号、仪器带宽和可用记录长度。

输出列随物理量分别为 `displacement_m`、`velocity_m_s`、`acceleration_m_s2` 和 `native_value`。仓库中的独立参考记录给出了使用频带、每个 UTC 样点的速度和允许误差。[五分钟真实波形](../tests/reference/README.md#five-minutes-of-ground-velocity)
