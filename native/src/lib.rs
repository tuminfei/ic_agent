// The only ABI input is a fixed buffer owned by the caller for this call.
// Layout: compressed signature (48), compressed key (96), state root (32).
#[no_mangle]
pub extern "C" fn ic_agent_verify_root_v1(input: &[u8; 176]) -> i32 {
    let mut message = [0u8; 46];
    message[..14].copy_from_slice(b"\x0dic-state-root");
    message[14..].copy_from_slice(&input[144..]);
    let signature = &input[..48];
    let key = &input[48..144];
    // Require compressed, finite points. The library checks canonical
    // encoding and subgroup membership when deserializing both arguments.
    if signature[0] & 0xc0 != 0x80 || key[0] & 0xc0 != 0x80 {
        return 0;
    }
    i32::from(ic_verify_bls_signature::verify_bls_signature(signature, &message, key).is_ok())
}
