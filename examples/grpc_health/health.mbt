///|
/// The two messages of the standard gRPC health protocol
/// (`grpc.health.v1`), encoded by hand to keep the example free of
/// dependencies. Real plugins would use a protobuf code generator.

///|
#derive(Eq)
priv enum Health {
  Unknown
  Serving
  NotServing
  ServiceUnknown
}

///|
fn Health::name(self : Health) -> String {
  match self {
    Unknown => "UNKNOWN"
    Serving => "SERVING"
    NotServing => "NOT_SERVING"
    ServiceUnknown => "SERVICE_UNKNOWN"
  }
}

///|
/// `HealthCheckRequest { string service = 1; }`
fn encode_request(service : String) -> Bytes {
  if service == "" {
    return b""
  }
  let name = @utf8.encode(service)
  let buf = Buffer()
  buf.write_byte(0x0a)
  let mut n = name.length()
  while n >= 0x80 {
    buf.write_byte((n % 0x80 + 0x80).to_byte())
    n = n / 0x80
  }
  buf.write_byte(n.to_byte())
  buf.write_bytesview(name)
  buf.to_bytes()
}

///|
priv suberror MalformedReply

///|
/// A varint at `at` and the offset after it.
fn read_varint(
  data : Bytes,
  at : Int32,
) -> (UInt64, Int32) raise MalformedReply {
  let mut value = 0UL
  for i in 0..<10 {
    guard at + i < data.length() else { raise MalformedReply }
    let b = data[at + i].to_int()
    value = value | ((b % 0x80).to_uint64() << (7 * i))
    if b < 0x80 {
      return (value, at + i + 1)
    }
  }
  raise MalformedReply
}

///|
/// `HealthCheckResponse { ServingStatus status = 1; }`, skipping fields this
/// plugin does not know. A missing status is the enum's zero value.
fn decode_response(data : Bytes) -> Health raise MalformedReply {
  let mut status = 0UL
  let mut at = 0
  while at < data.length() {
    let (tag, next) = read_varint(data, at)
    let size = match tag % 8 {
      0 => {
        let (value, after) = read_varint(data, next)
        if tag / 8 == 1 {
          status = value
        }
        after - next
      }
      1 => 8
      2 => {
        let (len, after) = read_varint(data, next)
        guard len <= data.length().to_uint64() else { raise MalformedReply }
        after - next + len.to_int()
      }
      5 => 4
      _ => raise MalformedReply
    }
    guard size <= data.length() - next else { raise MalformedReply }
    at = next + size
  }
  match status {
    1 => Serving
    2 => NotServing
    3 => ServiceUnknown
    _ => Unknown
  }
}
