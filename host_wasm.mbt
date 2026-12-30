///|
/// Real proxy-wasm host: `env.proxy_*` imports of ABI v0.2.1.
///
/// Memory protocol: data we pass to the host lives in MoonBit-owned byte
/// arrays whose payload address is handed over directly. Data the host
/// returns is written into memory obtained from `proxy_on_memory_allocate`
/// (`memory_allocate` below) and then adopted as a `Bytes` without copying.

///|
fn proxy_log(level : Int32, ptr : Int32, len : Int32) -> Int32 = "env" "proxy_log"

///|
fn proxy_get_log_level(ret : Int32) -> Int32 = "env" "proxy_get_log_level"

///|
fn proxy_get_current_time_nanoseconds(ret : Int32) -> Int32 = "env" "proxy_get_current_time_nanoseconds"

///|
fn proxy_set_tick_period_milliseconds(ms : Int32) -> Int32 = "env" "proxy_set_tick_period_milliseconds"

///|
fn proxy_get_buffer_bytes(
  kind : Int32,
  start : Int32,
  max : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_get_buffer_bytes"

///|
fn proxy_set_buffer_bytes(
  kind : Int32,
  start : Int32,
  size : Int32,
  ptr : Int32,
  len : Int32,
) -> Int32 = "env" "proxy_set_buffer_bytes"

///|
fn proxy_get_header_map_pairs(
  kind : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_get_header_map_pairs"

///|
fn proxy_set_header_map_pairs(kind : Int32, ptr : Int32, len : Int32) -> Int32 = "env" "proxy_set_header_map_pairs"

///|
fn proxy_get_header_map_value(
  kind : Int32,
  kptr : Int32,
  klen : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_get_header_map_value"

///|
fn proxy_replace_header_map_value(
  kind : Int32,
  kptr : Int32,
  klen : Int32,
  vptr : Int32,
  vlen : Int32,
) -> Int32 = "env" "proxy_replace_header_map_value"

///|
fn proxy_add_header_map_value(
  kind : Int32,
  kptr : Int32,
  klen : Int32,
  vptr : Int32,
  vlen : Int32,
) -> Int32 = "env" "proxy_add_header_map_value"

///|
fn proxy_remove_header_map_value(
  kind : Int32,
  kptr : Int32,
  klen : Int32,
) -> Int32 = "env" "proxy_remove_header_map_value"

///|
fn proxy_get_property(
  pptr : Int32,
  plen : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_get_property"

///|
fn proxy_set_property(
  pptr : Int32,
  plen : Int32,
  vptr : Int32,
  vlen : Int32,
) -> Int32 = "env" "proxy_set_property"

///|
fn proxy_get_shared_data(
  kptr : Int32,
  klen : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
  ret_cas : Int32,
) -> Int32 = "env" "proxy_get_shared_data"

///|
fn proxy_set_shared_data(
  kptr : Int32,
  klen : Int32,
  vptr : Int32,
  vlen : Int32,
  cas : Int32,
) -> Int32 = "env" "proxy_set_shared_data"

///|
fn proxy_register_shared_queue(
  nptr : Int32,
  nlen : Int32,
  ret_id : Int32,
) -> Int32 = "env" "proxy_register_shared_queue"

///|
fn proxy_resolve_shared_queue(
  vptr : Int32,
  vlen : Int32,
  nptr : Int32,
  nlen : Int32,
  ret_id : Int32,
) -> Int32 = "env" "proxy_resolve_shared_queue"

///|
fn proxy_enqueue_shared_queue(id : Int32, ptr : Int32, len : Int32) -> Int32 = "env" "proxy_enqueue_shared_queue"

///|
fn proxy_dequeue_shared_queue(
  id : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_dequeue_shared_queue"

///|
fn proxy_continue_stream(kind : Int32) -> Int32 = "env" "proxy_continue_stream"

///|
fn proxy_close_stream(kind : Int32) -> Int32 = "env" "proxy_close_stream"

///|
fn proxy_send_local_response(
  code : Int32,
  dptr : Int32,
  dlen : Int32,
  bptr : Int32,
  blen : Int32,
  hptr : Int32,
  hlen : Int32,
  grpc : Int32,
) -> Int32 = "env" "proxy_send_local_response"

///|
fn proxy_http_call(
  uptr : Int32,
  ulen : Int32,
  hptr : Int32,
  hlen : Int32,
  bptr : Int32,
  blen : Int32,
  tptr : Int32,
  tlen : Int32,
  timeout : Int32,
  ret_token : Int32,
) -> Int32 = "env" "proxy_http_call"

///|
fn proxy_set_effective_context(id : Int32) -> Int32 = "env" "proxy_set_effective_context"

///|
fn proxy_done() -> Int32 = "env" "proxy_done"

///|
fn proxy_define_metric(
  kind : Int32,
  nptr : Int32,
  nlen : Int32,
  ret_id : Int32,
) -> Int32 = "env" "proxy_define_metric"

///|
fn proxy_increment_metric(id : Int32, delta : Int64) -> Int32 = "env" "proxy_increment_metric"

///|
fn proxy_record_metric(id : Int32, value : UInt64) -> Int32 = "env" "proxy_record_metric"

///|
fn proxy_get_metric(id : Int32, ret : Int32) -> Int32 = "env" "proxy_get_metric"

///|
fn proxy_grpc_call(
  uptr : Int32,
  ulen : Int32,
  sptr : Int32,
  slen : Int32,
  mptr : Int32,
  mlen : Int32,
  hptr : Int32,
  hlen : Int32,
  bptr : Int32,
  blen : Int32,
  timeout : Int32,
  ret_token : Int32,
) -> Int32 = "env" "proxy_grpc_call"

///|
fn proxy_grpc_stream(
  uptr : Int32,
  ulen : Int32,
  sptr : Int32,
  slen : Int32,
  mptr : Int32,
  mlen : Int32,
  hptr : Int32,
  hlen : Int32,
  ret_token : Int32,
) -> Int32 = "env" "proxy_grpc_stream"

///|
fn proxy_grpc_send(
  token : Int32,
  ptr : Int32,
  len : Int32,
  end_stream : Int32,
) -> Int32 = "env" "proxy_grpc_send"

///|
fn proxy_grpc_close(token : Int32) -> Int32 = "env" "proxy_grpc_close"

///|
fn proxy_grpc_cancel(token : Int32) -> Int32 = "env" "proxy_grpc_cancel"

///|
fn proxy_get_status(
  ret_code : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_get_status"

///|
fn proxy_call_foreign_function(
  nptr : Int32,
  nlen : Int32,
  aptr : Int32,
  alen : Int32,
  ret_ptr : Int32,
  ret_len : Int32,
) -> Int32 = "env" "proxy_call_foreign_function"

// ---- raw memory helpers -------------------------------------------------

// These helpers follow the MoonBit FFI of wit-bindgen
// (crates/moonbit/src/ffi/ffi.mbt): `$moonbit.gc.malloc` + `init_array8`
// gives a reference-counted byte block whose payload address is what the
// host sees, and `decref` releases it. Compile-time constants (`b"..."`)
// are static objects that `decref` leaves alone, so borrowing them through
// `with_bytes` is safe. Like the reference, `mem_malloc` asks for 4 bytes
// more than needed (a trailing byte keeps the payload of an empty block
// addressable). The host only writes out-parameters on `Ok`; the slots are
// zeroed first anyway, so a host that returns early never leaves garbage
// to be read as a pointer.

///|
extern "wasm" fn mem_malloc(size : Int32) -> Int32 =
  #|(func (param i32) (result i32) (local i32)
  #| local.get 0 i32.const 4 i32.add call $moonbit.gc.malloc
  #| local.tee 1 i32.const 0 call $moonbit.init_array8
  #| local.get 1)

///|
extern "wasm" fn mem_free(ptr : Int32) =
  #|(func (param i32) local.get 0 call $moonbit.decref)

///|
#owned(bytes)
extern "wasm" fn bytes_ptr(bytes : Bytes) -> Int32 =
  #|(func (param i32) (result i32) local.get 0)

///|
extern "wasm" fn adopt_bytes(ptr : Int32, len : Int32) -> Bytes =
  #|(func (param i32) (param i32) (result i32) (local i32)
  #| local.get 0 local.tee 2
  #| local.get 1 call $moonbit.init_array8
  #| local.get 2)

///|
extern "wasm" fn load32(ptr : Int32) -> Int32 =
  #|(func (param i32) (result i32) local.get 0 i32.load)

///|
extern "wasm" fn store32(ptr : Int32, value : Int32) =
  #|(func (param i32) (param i32) local.get 0 local.get 1 i32.store)

///|
extern "wasm" fn load64(ptr : Int32) -> Int64 =
  #|(func (param i32) (result i64) local.get 0 i64.load)

///|
/// Entry point for `proxy_on_memory_allocate`.
pub fn memory_allocate(size : Int32) -> Int32 {
  mem_malloc(size)
}

///|
/// Scratch area for host out-parameters (two pointers + a u32/u64).
#valtype
priv struct Ret {
  ptr : Int32
}

///|
/// One scratch block for the whole VM, allocated on first use and never
/// freed. A host call is synchronous and the only guest code it can run is
/// `proxy_on_memory_allocate`, which never touches the block, so two `Ret`s
/// are never live at once. This saves a malloc and a decref per host call.
let ret_block : Ref[Int32] = { val: 0, }

///|
fn Ret::new() -> Ret {
  if ret_block.val == 0 {
    ret_block.val = mem_malloc(16)
  }
  let ptr = ret_block.val
  for i in 0..<4 {
    store32(ptr + i * 4, 0)
  }
  { ptr, }
}

///|
fn Ret::slot(self : Ret, i : Int32) -> Int32 {
  self.ptr + i * 4
}

///|
/// Adopt the (data, len) pair the host wrote into slots `at` and `at + 1`.
fn Ret::take_bytes(self : Ret, at~ : Int32 = 0) -> Bytes {
  let data = load32(self.slot(at))
  let len = load32(self.slot(at + 1))
  if data == 0 {
    b""
  } else {
    adopt_bytes(data, len)
  }
}

///|
fn Ret::free(_ : Ret) -> Unit {
  // The block is reused; see `ret_block`.
}

///|
/// Copy the `len` UTF-16 units of `s` to `dst`, one byte each. Returns whether
/// all of them were ASCII; if not, what was written is not usable.
#borrow(s)
extern "wasm" fn narrow_ascii(s : String, len : Int32, dst : Int32) -> Bool =
  #|(func (param i32) (param i32) (param i32) (result i32) (local i32) (local i32)
  #| (local.set 1 (i32.add (local.get 2) (local.get 1)))
  #| (block $done (loop $next
  #|  (br_if $done (i32.eq (local.get 2) (local.get 1)))
  #|  (i32.store8 (local.get 2) (local.tee 3 (i32.load16_u (local.get 0))))
  #|  (local.set 4 (i32.or (local.get 4) (local.get 3)))
  #|  (local.set 0 (i32.add (local.get 0) (i32.const 2)))
  #|  (local.set 2 (i32.add (local.get 2) (i32.const 1)))
  #|  (br $next)))
  #| (i32.lt_u (local.get 4) (i32.const 128)))

///|
const TEXT_BLOCK_SIZE : Int32 = 1024

///|
/// Holds the text arguments of one host call. Shared for the same reason as
/// `ret_block`: the host has read them by the time the call returns.
let text_block : Ref[Int32] = { val: 0, }

///|
/// A string argument of a host call, as UTF-8. Short ASCII text, which is
/// nearly every header and log line, goes into `text_block`; anything else is
/// encoded into a block of its own.
#valtype
priv struct Text {
  ptr : Int32
  len : Int32
  /// Bytes of `text_block` in use, where the next argument may start.
  end : Int32
  owned : Bool
}

///|
fn Text::new(s : String, after~ : Int32 = 0) -> Text {
  let len = s.length()
  if len <= TEXT_BLOCK_SIZE - after {
    if text_block.val == 0 {
      text_block.val = mem_malloc(TEXT_BLOCK_SIZE)
    }
    let ptr = text_block.val + after
    if narrow_ascii(s, len, ptr) {
      return { ptr, len, end: after + len, owned: false, }
    }
  }
  let b = @utf8.encode(s)
  let len = b.length()
  { ptr: bytes_ptr(b), len, end: after, owned: true, }
}

///|
fn Text::free(self : Text) -> Unit {
  if self.owned {
    mem_free(self.ptr)
  }
}

///|
priv struct FfiHost {}

///|
fn default_host() -> &Host {
  FfiHost::{ }
}

///|
/// Call `f(ptr, len)` with a borrowed view of `b`.
fn[T] with_bytes(b : Bytes, f : (Int32, Int32) -> T) -> T {
  let len = b.length()
  let p = bytes_ptr(b)
  let r = f(p, len)
  mem_free(p)
  r
}

///|
fn[T] with_str(s : String, f : (Int32, Int32) -> T) -> T {
  with_bytes(@utf8.encode(s), f)
}

///|
fn get_with(call : (Ret) -> Int32) -> (Status, Bytes) {
  let ret = Ret::new()
  let st = Status::from_int(call(ret))
  let data = if st == Ok { ret.take_bytes() } else { b"" }
  ret.free()
  (st, data)
}

///|
// Logging and single-header calls run on nearly every request, so they call
// the host directly: the closures of `with_str` and `get_with` are
// heap-allocated, and `Text` avoids allocating for the arguments.

///|
impl Host for FfiHost with fn log(_, level, msg) {
  let m = Text::new(msg)
  let st = proxy_log(level.to_int(), m.ptr, m.len)
  m.free()
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn log_bytes(_, level, msg) {
  let len = msg.length()
  let p = bytes_ptr(msg)
  let st = proxy_log(level.to_int(), p, len)
  mem_free(p)
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn get_log_level(_) {
  let ret = Ret::new()
  let st = proxy_get_log_level(ret.ptr)
  let level = if st == 0 { load32(ret.ptr) } else { 0 }
  ret.free()
  LogLevel::from_int(level)
}

///|
impl Host for FfiHost with fn get_current_time_nanos(_) {
  let ret = Ret::new()
  let _ = proxy_get_current_time_nanoseconds(ret.ptr)
  let t = load64(ret.ptr)
  ret.free()
  t
}

///|
impl Host for FfiHost with fn set_tick_period_ms(_, ms) {
  Status::from_int(proxy_set_tick_period_milliseconds(ms))
}

///|
impl Host for FfiHost with fn get_buffer(_, kind, start, max) {
  get_with(fn(ret) {
    proxy_get_buffer_bytes(kind.to_int(), start, max, ret.slot(0), ret.slot(1))
  })
}

///|
impl Host for FfiHost with fn set_buffer(_, kind, start, size, data) {
  Status::from_int(
    with_bytes(data, fn(p, l) {
      proxy_set_buffer_bytes(kind.to_int(), start, size, p, l)
    }),
  )
}

///|
impl Host for FfiHost with fn get_map_pairs(_, kind) {
  get_with(fn(ret) {
    proxy_get_header_map_pairs(kind.to_int(), ret.slot(0), ret.slot(1))
  })
}

///|
impl Host for FfiHost with fn set_map_pairs(_, kind, data) {
  Status::from_int(
    with_bytes(data, fn(p, l) {
      proxy_set_header_map_pairs(kind.to_int(), p, l)
    }),
  )
}

///|
impl Host for FfiHost with fn get_map_value(_, kind, key) {
  let k = Text::new(key)
  let ret = Ret::new()
  let st = proxy_get_header_map_value(
    kind.to_int(),
    k.ptr,
    k.len,
    ret.slot(0),
    ret.slot(1),
  )
  k.free()
  let st = Status::from_int(st)
  (st, if st == Ok { ret.take_bytes() } else { b"" })
}

///|
impl Host for FfiHost with fn replace_map_value(_, kind, key, value) {
  let k = Text::new(key)
  let v = Text::new(value, after=k.end)
  let st = proxy_replace_header_map_value(
    kind.to_int(),
    k.ptr,
    k.len,
    v.ptr,
    v.len,
  )
  k.free()
  v.free()
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn replace_map_value_bytes(_, kind, key, value) {
  let k = Text::new(key)
  let vl = value.length()
  let vp = bytes_ptr(value)
  let st = proxy_replace_header_map_value(kind.to_int(), k.ptr, k.len, vp, vl)
  k.free()
  mem_free(vp)
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn add_map_value(_, kind, key, value) {
  let k = Text::new(key)
  let v = Text::new(value, after=k.end)
  let st = proxy_add_header_map_value(kind.to_int(), k.ptr, k.len, v.ptr, v.len)
  k.free()
  v.free()
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn add_map_value_bytes(_, kind, key, value) {
  let k = Text::new(key)
  let vl = value.length()
  let vp = bytes_ptr(value)
  let st = proxy_add_header_map_value(kind.to_int(), k.ptr, k.len, vp, vl)
  k.free()
  mem_free(vp)
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn remove_map_value(_, kind, key) {
  let k = Text::new(key)
  let st = proxy_remove_header_map_value(kind.to_int(), k.ptr, k.len)
  k.free()
  Status::from_int(st)
}

///|
impl Host for FfiHost with fn get_property(_, path) {
  with_bytes(path, fn(pp, pl) {
    get_with(fn(ret) { proxy_get_property(pp, pl, ret.slot(0), ret.slot(1)) })
  })
}

///|
impl Host for FfiHost with fn set_property(_, path, value) {
  Status::from_int(
    with_bytes(path, fn(pp, pl) {
      with_bytes(value, fn(vp, vl) { proxy_set_property(pp, pl, vp, vl) })
    }),
  )
}

///|
impl Host for FfiHost with fn get_shared_data(_, key) {
  with_str(key, fn(kp, kl) {
    let ret = Ret::new()
    let st = Status::from_int(
      proxy_get_shared_data(kp, kl, ret.slot(0), ret.slot(1), ret.slot(2)),
    )
    let (data, cas) = if st == Ok {
      (ret.take_bytes(), load32(ret.slot(2)))
    } else {
      (b"", 0)
    }
    ret.free()
    (st, data, cas)
  })
}

///|
impl Host for FfiHost with fn set_shared_data(_, key, value, cas) {
  Status::from_int(
    with_str(key, fn(kp, kl) {
      with_bytes(value, fn(vp, vl) {
        proxy_set_shared_data(kp, kl, vp, vl, cas)
      })
    }),
  )
}

///|
fn get_id(call : (Int32) -> Int32) -> (Status, Int32) {
  let ret = Ret::new()
  let st = Status::from_int(call(ret.ptr))
  let id = if st == Ok { load32(ret.ptr) } else { 0 }
  ret.free()
  (st, id)
}

///|
impl Host for FfiHost with fn register_shared_queue(_, name) {
  with_str(name, fn(np, nl) {
    get_id(fn(r) { proxy_register_shared_queue(np, nl, r) })
  })
}

///|
impl Host for FfiHost with fn resolve_shared_queue(_, vm_id, name) {
  with_str(vm_id, fn(vp, vl) {
    with_str(name, fn(np, nl) {
      get_id(fn(r) { proxy_resolve_shared_queue(vp, vl, np, nl, r) })
    })
  })
}

///|
impl Host for FfiHost with fn enqueue_shared_queue(_, id, data) {
  Status::from_int(
    with_bytes(data, fn(p, l) { proxy_enqueue_shared_queue(id, p, l) }),
  )
}

///|
impl Host for FfiHost with fn dequeue_shared_queue(_, id) {
  get_with(fn(ret) { proxy_dequeue_shared_queue(id, ret.slot(0), ret.slot(1)) })
}

///|
impl Host for FfiHost with fn continue_stream(_, kind) {
  Status::from_int(proxy_continue_stream(kind.to_int()))
}

///|
impl Host for FfiHost with fn close_stream(_, kind) {
  Status::from_int(proxy_close_stream(kind.to_int()))
}

///|
impl Host for FfiHost with fn send_local_response(
  _,
  code,
  details,
  body,
  headers,
  grpc,
) {
  Status::from_int(
    with_str(details, fn(dp, dl) {
      with_bytes(body, fn(bp, bl) {
        with_bytes(headers, fn(hp, hl) {
          proxy_send_local_response(code, dp, dl, bp, bl, hp, hl, grpc)
        })
      })
    }),
  )
}

///|
impl Host for FfiHost with fn http_call(
  _,
  upstream,
  headers,
  body,
  trailers,
  timeout,
) {
  with_str(upstream, fn(up, ul) {
    with_bytes(headers, fn(hp, hl) {
      with_bytes(body, fn(bp, bl) {
        with_bytes(trailers, fn(tp, tl) {
          get_id(fn(r) {
            proxy_http_call(up, ul, hp, hl, bp, bl, tp, tl, timeout, r)
          })
        })
      })
    })
  })
}

///|
impl Host for FfiHost with fn set_effective_context(_, id) {
  Status::from_int(proxy_set_effective_context(id))
}

///|
impl Host for FfiHost with fn done(_) {
  Status::from_int(proxy_done())
}

///|
impl Host for FfiHost with fn define_metric(_, kind, name) {
  with_str(name, fn(np, nl) {
    get_id(fn(r) { proxy_define_metric(kind.to_int(), np, nl, r) })
  })
}

///|
impl Host for FfiHost with fn increment_metric(_, id, delta) {
  Status::from_int(proxy_increment_metric(id, delta))
}

///|
impl Host for FfiHost with fn record_metric(_, id, value) {
  Status::from_int(proxy_record_metric(id, value))
}

///|
impl Host for FfiHost with fn get_metric(_, id) {
  let ret = Ret::new()
  let st = Status::from_int(proxy_get_metric(id, ret.ptr))
  let v = if st == Ok { load64(ret.ptr).reinterpret_as_uint64() } else { 0 }
  ret.free()
  (st, v)
}

///|
impl Host for FfiHost with fn grpc_call(
  _,
  upstream,
  service,
  rpc,
  metadata,
  message,
  timeout,
) {
  with_str(upstream, fn(up, ul) {
    with_str(service, fn(sp, sl) {
      with_str(rpc, fn(mp, ml) {
        with_bytes(metadata, fn(hp, hl) {
          with_bytes(message, fn(bp, bl) {
            get_id(fn(r) {
              proxy_grpc_call(
                up, ul, sp, sl, mp, ml, hp, hl, bp, bl, timeout, r,
              )
            })
          })
        })
      })
    })
  })
}

///|
impl Host for FfiHost with fn grpc_stream(_, upstream, service, rpc, metadata) {
  with_str(upstream, fn(up, ul) {
    with_str(service, fn(sp, sl) {
      with_str(rpc, fn(mp, ml) {
        with_bytes(metadata, fn(hp, hl) {
          get_id(fn(r) { proxy_grpc_stream(up, ul, sp, sl, mp, ml, hp, hl, r) })
        })
      })
    })
  })
}

///|
impl Host for FfiHost with fn grpc_send(_, token, message, end_of_stream) {
  Status::from_int(
    with_bytes(message, fn(p, l) {
      proxy_grpc_send(token, p, l, bool_to_int(end_of_stream))
    }),
  )
}

///|
impl Host for FfiHost with fn grpc_close(_, token) {
  Status::from_int(proxy_grpc_close(token))
}

///|
impl Host for FfiHost with fn grpc_cancel(_, token) {
  Status::from_int(proxy_grpc_cancel(token))
}

///|
impl Host for FfiHost with fn get_grpc_status(_) {
  let ret = Ret::new()
  let st = Status::from_int(
    proxy_get_status(ret.slot(0), ret.slot(1), ret.slot(2)),
  )
  let (code, message) = if st == Ok {
    (load32(ret.slot(0)), ret.take_bytes(at=1))
  } else {
    (0, b"")
  }
  ret.free()
  (st, code, message)
}

///|
impl Host for FfiHost with fn call_foreign_function(_, name, arguments) {
  with_str(name, fn(np, nl) {
    with_bytes(arguments, fn(ap, al) {
      get_with(fn(ret) {
        proxy_call_foreign_function(np, nl, ap, al, ret.slot(0), ret.slot(1))
      })
    })
  })
}
