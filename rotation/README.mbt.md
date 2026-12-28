# 水平峰值和运动方向

拿到校准后的北向和东向序列，就可以求同一时刻的最大水平合量。两列应使用相同单位、时钟和采样率。下例的第二个样本向北 3 µm/s、向西 4 µm/s，合速度为 5 µm/s。

```mbt check
///|
test {
  let north = [0.0, 3.0, 0.0]
  let east = [4.5, -4.0, 1.0]
  let peak = @rotation.horizontal_peak(north[:], east[:]).unwrap()
  assert_eq(peak.index, 1)
  assert_eq(peak.magnitude, 5.0)
  assert_true((peak.azimuth_deg.unwrap() - 306.87).abs() < 0.01)
}
```

用 `trace.times[peak.index]` 取回时刻。方位角从真北顺时针量到运动矢量，范围为 [0°, 360°)。全零时方向为 `None`，并列峰值取第一个样本。分段数据应逐段计算，每段索引都从 0 开始。
