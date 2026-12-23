//! One opt-in, current-user telemetry login. Never return this record over IPC.
#[derive(Clone, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Profile {
    pub port: u16,
    pub secret: String,
}

impl Drop for Profile {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        self.secret.zeroize();
    }
}

pub trait Vault: Send + Sync {
    fn read(&self) -> Result<Option<Profile>, &'static str>;
    fn save(&self, profile: &Profile) -> Result<(), &'static str>;
    fn forget(&self) -> Result<(), &'static str>;
}

pub fn local(_app: &tauri::App) -> Option<Box<dyn Vault>> {
    use tauri::Manager;
    for_dir(&_app.path().app_local_data_dir().ok()?)
}

pub fn for_dir(_dir: &std::path::Path) -> Option<Box<dyn Vault>> {
    #[cfg(windows)]
    {
        // Isolated mock runs must never open a player's saved connection.
        if std::env::var_os("VEGA_DISABLE_SAVED_LINK").is_some() {
            return None;
        }
        Some(Box::new(WindowsVault(_dir.join("telemetry.dpapi"))))
    }
    #[cfg(not(windows))]
    None
}

#[cfg(windows)]
struct WindowsVault(std::path::PathBuf);

// DPAPI and disk operations are synchronous. Hand the executor's other tasks to a
// free worker, keeping the rare login transition serialized with switch/forget.
#[cfg(windows)]
impl Vault for WindowsVault {
    fn read(&self) -> Result<Option<Profile>, &'static str> {
        tokio::task::block_in_place(|| self.load())
    }
    fn save(&self, profile: &Profile) -> Result<(), &'static str> {
        tokio::task::block_in_place(|| self.write(profile))
    }
    fn forget(&self) -> Result<(), &'static str> {
        tokio::task::block_in_place(|| self.remove())
    }
}

#[cfg(windows)]
impl WindowsVault {
    fn load(&self) -> Result<Option<Profile>, &'static str> {
        use std::io::Read;
        let err = "无法读取已保存的口令";
        let file = match std::fs::File::open(&self.0) {
            Ok(file) => file,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(_) => return Err(err),
        };
        let mut blob = Vec::new();
        file.take(16385).read_to_end(&mut blob).map_err(|_| err)?;
        if blob.is_empty() || blob.len() > 16384 {
            return Err(err);
        }
        let bytes = zeroize::Zeroizing::new(dpapi(&mut blob, false)?);
        serde_json::from_slice(&bytes).map(Some).map_err(|_| err)
    }

    fn write(&self, profile: &Profile) -> Result<(), &'static str> {
        use std::{fs, io::Write};
        let err = "无法保存遥测口令";
        let mut bytes = zeroize::Zeroizing::new(serde_json::to_vec(profile).map_err(|_| err)?);
        let blob = dpapi(&mut bytes, true)?;
        fs::create_dir_all(self.0.parent().ok_or(err)?).map_err(|_| err)?;
        // Replacing a login requires forgetting it first. Never overwrite another instance's
        // profile or leave extra copies beside it. An incomplete blob cannot be decrypted.
        let mut file = fs::File::create_new(&self.0).map_err(|_| err)?;
        let result = file.write_all(&blob).and_then(|_| file.sync_all());
        drop(file);
        result.map_err(|_| {
            let _ = fs::remove_file(&self.0);
            err
        })
    }

    fn remove(&self) -> Result<(), &'static str> {
        match std::fs::remove_file(&self.0) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err("无法删除已保存的口令"),
        }
    }
}

// Shared with the LAN certificate store. No plaintext or machine-wide fallback.
#[cfg(windows)]
pub fn dpapi(bytes: &mut [u8], seal: bool) -> Result<Vec<u8>, &'static str> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::{
        Foundation::LocalFree,
        Security::Cryptography::{
            CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
        },
    };
    let input = CRYPT_INTEGER_BLOB {
        cbData: bytes.len().try_into().map_err(|_| "本机凭据过大")?,
        pbData: bytes.as_mut_ptr(),
    };
    let mut out = CRYPT_INTEGER_BLOB::default();
    // SAFETY: input lives for the entire synchronous call. DPAPI supplies the result buffer;
    // copy only its reported length and release it with the matching Windows allocator.
    unsafe {
        let ok = if seal {
            CryptProtectData(
                &input,
                null(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        } else {
            CryptUnprotectData(
                &input,
                null_mut(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 || out.pbData.is_null() {
            return Err("无法使用当前 Windows 账户保护或读取本机凭据");
        }
        let buf = std::slice::from_raw_parts_mut(out.pbData, out.cbData as usize);
        let copy = buf.to_vec();
        buf.fill(0);
        LocalFree(out.pbData.cast());
        Ok(copy)
    }
}

#[cfg(all(test, windows))]
#[test]
fn current_user_roundtrip_and_corrupt_file() {
    let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    let store = WindowsVault(dir.join("telemetry.dpapi"));
    assert!(store.read().unwrap().is_none());
    for port in [2942, 41234] {
        let profile = Profile {
            port,
            secret: uuid::Uuid::new_v4().to_string(),
        };
        store.save(&profile).unwrap();
        let blob = std::fs::read(&store.0).unwrap();
        assert!(!blob
            .windows(profile.secret.len())
            .any(|w| w == profile.secret.as_bytes()));
        let saved = store.read().unwrap().unwrap();
        assert_eq!(saved.port, port);
        assert!(saved.secret == profile.secret);
        assert!(store.save(&profile).is_err());
        store.forget().unwrap();
        assert!(store.read().unwrap().is_none());
    }
    std::fs::write(&store.0, b"invalid").unwrap();
    assert!(store.read().is_err());
    store.forget().unwrap();
    store.forget().unwrap();
    std::fs::remove_dir(dir).unwrap();
}
