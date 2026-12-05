///|
fn main {
  // A sensor with one real pole at −1 rad/s and a digitizer gain of 2.
  let xml =
    #|<FDSNStationXML xmlns="http://www.fdsn.org/xml/station/1" schemaVersion="1.2">
    #|  <Network code="XX"><Station code="LAB"><Channel code="BHZ" locationCode="00">
    #|    <SampleRate>20</SampleRate><Response>
    #|      <InstrumentSensitivity><Value>2</Value><Frequency>0</Frequency>
    #|        <InputUnits><Name>M/S</Name></InputUnits><OutputUnits><Name>COUNTS</Name></OutputUnits>
    #|      </InstrumentSensitivity>
    #|      <Stage number="1"><PolesZeros>
    #|        <InputUnits><Name>M/S</Name></InputUnits><OutputUnits><Name>COUNTS</Name></OutputUnits>
    #|        <PzTransferFunctionType>LAPLACE (RADIANS/SECOND)</PzTransferFunctionType>
    #|        <NormalizationFactor>1</NormalizationFactor><NormalizationFrequency>0</NormalizationFrequency>
    #|        <Pole number="0"><Real>-1</Real><Imaginary>0</Imaginary></Pole>
    #|      </PolesZeros><StageGain><Value>2</Value><Frequency>0</Frequency></StageGain></Stage>
    #|    </Response></Channel></Station></Network>
    #|</FDSNStationXML>
  let inventory = @station.parse(xml).unwrap()
  let c = @station.select(inventory, "XX.LAB.00.BHZ", "2020-01-01").unwrap()
  let h = @station.evaluate(
      c,
      [1.0 / (2.0 * 3.141592653589793)],
      motion=Velocity,
    ).unwrap()[0]
  println(@station.channel_id(c))
  println(
    "response = " +
    h.re.to_string() +
    " + (" +
    h.im.to_string() +
    ")i counts/(m/s)",
  )
}
