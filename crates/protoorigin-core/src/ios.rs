// Swift 只借用输入，返回值归 Rust 分配，调用方复制后由 po_free 原地擦除并释放。
use super::*;
use crypto_box::{PublicKey, SecretKey};
use std::{
    ffi::{c_char, CStr},
    ptr, slice,
};
use zeroize::Zeroize;

#[repr(C)]
pub struct Buffer {
    data: *mut u8,
    len: usize,
}

impl Buffer {
    fn from_result(result: Result<Vec<u8>>) -> Self {
        match result {
            Ok(bytes) => {
                let mut bytes = bytes.into_boxed_slice();
                let buffer = Self {
                    data: bytes.as_mut_ptr(),
                    len: bytes.len(),
                };
                Box::leak(bytes);
                buffer
            }
            Err(_) => Self {
                data: ptr::null_mut(),
                len: 0,
            },
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn po_free(input: Buffer) {
    let mut bytes = Box::from_raw(ptr::slice_from_raw_parts_mut(input.data, input.len));
    bytes.zeroize();
}

#[no_mangle]
pub unsafe extern "C" fn po_argon2id(
    password: *const u8,
    len: usize,
    salt: *const [u8; 16],
) -> Buffer {
    Buffer::from_result(
        derive_key(slice::from_raw_parts(password, len), &*salt).map(|key| key.to_vec()),
    )
}

#[no_mangle]
pub unsafe extern "C" fn po_record(
    key: *const [u8; 32],
    vault: *const c_char,
    context: *const c_char,
    data: *const u8,
    len: usize,
    encrypt: bool,
) -> Buffer {
    Buffer::from_result((|| {
        let input = slice::from_raw_parts(data, len);
        let id = CStr::from_ptr(vault).to_str()?;
        let context = CStr::from_ptr(context).to_str()?;
        if encrypt {
            Ok(seal_with(&*key, id, context, input)?.into_bytes())
        } else {
            let mut bytes = unseal_with(&*key, id, context, std::str::from_utf8(input)?)?;
            Ok(std::mem::take(&mut *bytes))
        }
    })())
}

#[no_mangle]
pub unsafe extern "C" fn po_box(
    key: *const [u8; 32],
    data: *const u8,
    len: usize,
    encrypt: bool,
) -> Buffer {
    let input = slice::from_raw_parts(data, len);
    let result = if encrypt {
        PublicKey::from(*key).seal(&mut OsRng, input)
    } else {
        SecretKey::from(*key).unseal(input)
    };
    Buffer::from_result(result.map_err(|_| anyhow!("设备密文处理失败")))
}
