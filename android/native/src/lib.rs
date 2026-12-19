use anyhow::{anyhow, bail, Result};
use chacha20poly1305::{aead::Aead, ChaCha20Poly1305, KeyInit, Nonce};
use crypto_box::{PublicKey, SecretKey};
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};
use hkdf::Hkdf;
use jni::{
    objects::{JByteArray, JObject, JString},
    sys::{jboolean, jbyteArray, jstring, JNI_FALSE, JNI_TRUE},
    JNIEnv,
};
use rand::rngs::OsRng;
use sha2::{Digest, Sha256};
use zeroize::{Zeroize, Zeroizing};

fn bytes(env: &mut JNIEnv, value: &JByteArray) -> Result<Zeroizing<Vec<u8>>> {
    Ok(Zeroizing::new(env.convert_byte_array(value)?))
}

fn fixed<const N: usize>(env: &mut JNIEnv, value: &JByteArray) -> Result<Zeroizing<[u8; N]>> {
    let raw = bytes(env, value)?;
    Ok(Zeroizing::new(
        raw.as_slice()
            .try_into()
            .map_err(|_| anyhow!("密钥或参数长度无效"))?,
    ))
}

fn text(env: &mut JNIEnv, value: &JString) -> Result<String> {
    Ok(env.get_string(value)?.into())
}

// JNI 拷贝后立即擦除 Rust 的敏感缓冲区，错误以异常传给调用方，不返回伪成功数据。
fn output(env: &mut JNIEnv, result: Result<Zeroizing<Vec<u8>>>) -> jbyteArray {
    match result.and_then(|value| Ok(env.byte_array_from_slice(&value)?.into_raw())) {
        Ok(value) => value,
        Err(error) => {
            let _ = env.throw_new("java/lang/IllegalArgumentException", error.to_string());
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_derive(
    mut env: JNIEnv,
    _: JObject,
    password: JByteArray,
    salt: JByteArray,
) -> jbyteArray {
    let result = (|| {
        let password = bytes(&mut env, &password)?;
        let salt = fixed::<16>(&mut env, &salt)?;
        if password.is_empty() {
            bail!("主密码不能为空");
        }
        Ok(Zeroizing::new(
            protoorigin_core::derive_key(&password, salt.as_ref())?.to_vec(),
        ))
    })();
    output(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_seal(
    mut env: JNIEnv,
    _: JObject,
    key: JByteArray,
    vault: JString,
    context: JString,
    clear: JByteArray,
) -> jstring {
    let result = (|| -> Result<jstring> {
        let key = fixed::<32>(&mut env, &key)?;
        let vault = text(&mut env, &vault)?;
        let context = text(&mut env, &context)?;
        let clear = bytes(&mut env, &clear)?;
        let encoded = protoorigin_core::seal_with(&key, &vault, &context, &clear)?;
        Ok(env.new_string(encoded)?.into_raw())
    })();
    match result {
        Ok(value) => value,
        Err(error) => {
            let _ = env.throw_new("java/lang/IllegalArgumentException", error.to_string());
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_open(
    mut env: JNIEnv,
    _: JObject,
    key: JByteArray,
    vault: JString,
    context: JString,
    body: JString,
) -> jbyteArray {
    let result = (|| {
        let key = fixed::<32>(&mut env, &key)?;
        let vault = text(&mut env, &vault)?;
        let context = text(&mut env, &context)?;
        let body = text(&mut env, &body)?;
        protoorigin_core::unseal_with(&key, &vault, &context, &body)
    })();
    output(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_box(
    mut env: JNIEnv,
    _: JObject,
    key: JByteArray,
    data: JByteArray,
    encrypt: jboolean,
) -> jbyteArray {
    let result = (|| {
        let key = fixed::<32>(&mut env, &key)?;
        let data = bytes(&mut env, &data)?;
        let result = if encrypt != JNI_FALSE {
            PublicKey::from(*key).seal(&mut OsRng, &data)
        } else {
            SecretKey::from(*key).unseal(&data)
        };
        Ok(Zeroizing::new(
            result.map_err(|_| anyhow!("设备密文处理失败"))?,
        ))
    })();
    output(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_publicKey(
    mut env: JNIEnv,
    _: JObject,
    secret: JByteArray,
    signing: jboolean,
) -> jbyteArray {
    let result = (|| {
        let key = fixed::<32>(&mut env, &secret)?;
        let public = if signing != JNI_FALSE {
            SigningKey::from_bytes(&key).verifying_key().to_bytes()
        } else {
            SecretKey::from(*key).public_key().to_bytes()
        };
        Ok(Zeroizing::new(public.to_vec()))
    })();
    output(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_sign(
    mut env: JNIEnv,
    _: JObject,
    secret: JByteArray,
    data: JByteArray,
) -> jbyteArray {
    let result = (|| {
        let key = fixed::<32>(&mut env, &secret)?;
        let data = bytes(&mut env, &data)?;
        Ok(Zeroizing::new(
            SigningKey::from_bytes(&key).sign(&data).to_bytes().to_vec(),
        ))
    })();
    output(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_verify(
    mut env: JNIEnv,
    _: JObject,
    public: JByteArray,
    data: JByteArray,
    signature: JByteArray,
) -> jboolean {
    let result = (|| -> Result<bool> {
        let public = fixed::<32>(&mut env, &public)?;
        let signature = fixed::<64>(&mut env, &signature)?;
        let data = bytes(&mut env, &data)?;
        let key = VerifyingKey::from_bytes(&public).map_err(|_| anyhow!("签名公钥无效"))?;
        Ok(key
            .verify_strict(&data, &Signature::from_bytes(&signature))
            .is_ok())
    })();
    match result {
        Ok(true) => JNI_TRUE,
        Ok(false) => JNI_FALSE,
        Err(error) => {
            let _ = env.throw_new("java/lang/IllegalArgumentException", error.to_string());
            JNI_FALSE
        }
    }
}

fn legacy_key(password: &[u8], salt: &[u8]) -> Result<Zeroizing<Vec<u8>>> {
    // 与 iOS v1 SHA-256 迭代和 HKDF 的顺序完全一致，仅用于导入旧备份。
    let mut digest = Zeroizing::new(
        Sha256::new()
            .chain_update(salt)
            .chain_update(password)
            .finalize()
            .to_vec(),
    );
    for _ in 0..2048 {
        let next = Sha256::new()
            .chain_update(&*digest)
            .chain_update(salt)
            .finalize();
        digest.zeroize();
        digest.extend_from_slice(&next);
    }
    let mut key = Zeroizing::new(vec![0; 32]);
    Hkdf::<Sha256>::new(Some(salt), &digest)
        .expand(b"protoorigin-ios-vault-v1", &mut key)
        .map_err(|_| anyhow!("旧版密钥派生失败"))?;
    Ok(key)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_legacyKey(
    mut env: JNIEnv,
    _: JObject,
    password: JByteArray,
    salt: JByteArray,
) -> jbyteArray {
    let result = (|| {
        let password = bytes(&mut env, &password)?;
        let salt = fixed::<16>(&mut env, &salt)?;
        legacy_key(&password, salt.as_ref())
    })();
    output(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_protoorigin_android_Crypto_legacyOpen(
    mut env: JNIEnv,
    _: JObject,
    key: JByteArray,
    sealed: JByteArray,
) -> jbyteArray {
    let result = (|| {
        let key = fixed::<32>(&mut env, &key)?;
        let sealed = bytes(&mut env, &sealed)?;
        if sealed.len() < 28 {
            bail!("旧版密文被截断");
        }
        let clear = ChaCha20Poly1305::new((&*key).into())
            .decrypt(Nonce::from_slice(&sealed[..12]), &sealed[12..])
            .map_err(|_| anyhow!("密码错误或密文完整性校验失败"))?;
        Ok(Zeroizing::new(clear))
    })();
    output(&mut env, result)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn legacy_key_matches_swift_vector() {
        let key = legacy_key(b"test password", &[7; 16]).unwrap();
        // 固定样本由独立 CryptoKit 实现核对。
        assert_eq!(
            key.iter()
                .map(|byte| format!("{byte:02x}"))
                .collect::<String>(),
            "8f722cd72ae33dd9593f9f2ac92a54d68fdcef25adb71fd08685fe6b3a40c78b"
        );
    }
}
