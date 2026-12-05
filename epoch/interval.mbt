///|
/// Combined validity bounds of the network, station and channel. An absent
/// bound means the inventory leaves that end open.
pub fn effective_interval(
  channel : @model.Channel,
) -> Result[(UtcInstant?, UtcInstant?), String] {
  Ok(interval(channel)) catch {
    BadTime(message) => Err(message)
  }
}
