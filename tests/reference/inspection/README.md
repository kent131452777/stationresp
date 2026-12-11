# 波形预检独立参考

输入来自同仓库的 [EarthScope ANMO/COLA 记录](../README.md)，原始波形及 StationXML 的 SHA-256 由既有来源清单固定。此目录的 `manifest.json` 由 `tests/inspection_reference.py --regenerate` 使用 **libmseed 3.6.0 / pymseed 1.1.0** 独立生成，生成过程不运行 StationResp。

| 案例 | 构造方法 | 记录数 / 样点数 | 连续段 / 缺口 |
| --- | --- | --- | --- |
| continuous | 真实两站原始 miniSEED 2 记录混排 | 31 / 12,000 | 2 / 0 |
| missing-records | 两站各移除索引 7 的一条原始记录，再混排 | 29 / 11,180 | 4 / 2 |
| mixed-format | 原始 ANMO miniSEED 2 与 libmseed 无损转换的 COLA float64 miniSEED 3 拼接 | 31 / 12,000 | 2 / 0 |

每个连续段的首末样点时刻和计数由 libmseed 解码结果计算；两个缺口的起点为上条记录应有的下一采样时刻，时长分别是 20.45 秒和 20.55 秒，对应 409 和 411 个缺失采样位置。原始记录的微秒时钟变化仍保留在末样点。miniSEED 2 的段与缺口另由 **ObsPy 1.5.2** 实际读回核对；排序后使用 `merge(method=-1)` 只合并相邻记录，不填补缺测。[ObsPy 流与缺口接口](https://docs.obspy.org/packages/autogen/obspy.core.stream.Stream.get_gaps.html)

普通验证不需要安装这些科学依赖，直接运行：

```sh
python tests/inspection_reference.py
```

脚本核对固定输入摘要、报告计数、每段完整 UTC、采样率和原始字节偏移，然后按报告中的每个连续段实际调用 `correct-mseed`，核对校准输出恰好保留这些样点。另将配置中的 ANMO 删除、COLA 采样率改为 40 Hz，确认两种独立问题同时出现在同一份报告中并返回退出码 2。这是有意修改元数据的故障样例，不是台站原始配置。

此外，在原始 ANMO 样点上构造通道别名交接，核对交接点只属于新通道；移除第二条记录并在第三条起点换机，确认换机前的 368 个缺失采样位置、18.4 秒缺口仍被报告。另将继承时段改为不相容的日期，确认它和 COLA 采样率错误一起输出。这些配置变更均为受控故障场景。

六个平台的发布程序均执行同一脚本；生成独立参考的命令为：

```sh
python tests/inspection_reference.py --regenerate tests/reference/inspection/manifest.json
```

源文件的使用条件沿用 [数据说明](../README.md)。报告 JSON 的字段与退出码见[使用说明](../../../docs/inspection.md)。
