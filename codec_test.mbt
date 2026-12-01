///|
test "map round trip" {
  let pairs = [(":path", "/a?b=1"), ("x-name", "值"), ("empty", "")]
  let bytes = @moonproxy.serialize_map(pairs)
  inspect(bytes.length(), content="59")
  assert_eq(@moonproxy.deserialize_map(bytes), pairs)
}

///|
test "map wire layout matches spec" {
  let bytes = @moonproxy.serialize_map([("a", "bc")])
  inspect(
    bytes,
    content=(
      #|b"\x01\x00\x00\x00\x01\x00\x00\x00\x02\x00\x00\x00a\x00bc\x00"
    ),
  )
}

///|
test "empty map" {
  inspect(@moonproxy.serialize_map([]).length(), content="4")
  assert_eq(@moonproxy.deserialize_map(b""), [])
  assert_eq(@moonproxy.deserialize_map(b"\x00\x00\x00\x00"), [])
}

///|
test "malformed map is rejected" {
  let bad = [
    b"\x01\x00", b"\xff\xff\xff\x7f", b"\x01\x00\x00\x00\x05\x00\x00\x00\x00\x00\x00\x00ab",
  ]
  for b in bad {
    try @moonproxy.deserialize_map(b) catch {
      HostError(_, status) => inspect(status, content="ParseFailure")
    } noraise {
      _ => fail("expected a parse failure")
    }
  }
}

///|
test "property path" {
  inspect(
    @moonproxy.serialize_path(["request", "path"]),
    content=(
      #|b"request\x00path"
    ),
  )
}

///|
test "raw byte maps keep bytes that are not UTF-8" {
  let pairs = [(b"x-latin1", b"caf\xe9"), (b"x-bin", b"\xff\x00\xfe")]
  let bytes = @moonproxy.serialize_map_bytes(pairs)
  assert_eq(@moonproxy.deserialize_map_bytes(bytes), pairs)
  // The text API replaces the invalid bytes instead of failing.
  let text = @moonproxy.deserialize_map(bytes)
  inspect(text[0].1, content="caf\u{fffd}")
  // Text and raw serialization agree on valid UTF-8.
  assert_eq(
    @moonproxy.serialize_map([("k", "值")]),
    @moonproxy.serialize_map_bytes([(b"k", @utf8.encode("值"))]),
  )
}

///|
/// Deterministic generator for the randomized tests below.
fn next_rand(state : Ref[Int64], bound : Int32) -> Int32 {
  state.val = state.val * 6364136223846793005L + 1442695040888963407L
  (((state.val >> 33) & 0x7fffffffL) % bound.to_int64()).to_int()
}

///|
fn random_bytes(state : Ref[Int64], max_len : Int32) -> Bytes {
  let n = next_rand(state, max_len + 1)
  let raw = FixedArray::makei(n, fn(_) { next_rand(state, 256).to_byte() })
  Bytes::from_array(raw)
}

///|
test "random maps round trip, and every truncation is rejected" {
  let state = Ref(42L)
  for round in 0..<200 {
    let pairs = random_pairs(state)
    let bytes = @moonproxy.serialize_map_bytes(pairs)
    assert_eq(@moonproxy.deserialize_map_bytes(bytes), pairs)
    for cut in 1..<bytes.length() {
      try @moonproxy.deserialize_map_bytes(bytes[0:cut].to_owned()) catch {
        HostError(_, status) => inspect(status, content="ParseFailure")
      } noraise {
        _ => fail("round \{round}: a \{cut}-byte prefix parsed")
      }
    }
  }
}

///|
fn random_pairs(state : Ref[Int64]) -> Array[(Bytes, Bytes)] {
  let pairs = []
  for _ in 0..<next_rand(state, 6) {
    pairs.push((random_bytes(state, 12), random_bytes(state, 40)))
  }
  pairs
}

///|
test "corrupted maps either fail to parse or re-serialize to a prefix" {
  let state = Ref(7L)
  let mut parsed = 0
  let mut rejected = 0
  for _ in 0..<3000 {
    let valid = @moonproxy.serialize_map_bytes(random_pairs(state))
    let raw = FixedArray::makei(valid.length(), fn(i) { valid[i] })
    for _ in 0..<(1 + next_rand(state, 3)) {
      raw[next_rand(state, raw.length())] = next_rand(state, 256).to_byte()
    }
    let bytes = Bytes::from_array(raw)
    let pairs = @moonproxy.deserialize_map_bytes(bytes) catch {
      HostError(_, status) => {
        inspect(status, content="ParseFailure")
        rejected += 1
        continue
      }
    }
    parsed += 1
    let again = @moonproxy.serialize_map_bytes(pairs)
    assert_eq(again, bytes[0:again.length()].to_owned())
  }
  // Both paths must be exercised, not only one of them.
  assert_true(parsed > 100 && rejected > 100)
}
