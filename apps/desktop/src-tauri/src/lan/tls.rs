//! Private-IP TLS identity. The signing key is discarded immediately after issuing one leaf.
use rcgen::{
    BasicConstraints, CertificateParams, DnType, ExtendedKeyUsagePurpose, IsCa, Issuer, KeyPair,
    KeyUsagePurpose,
};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{net::Ipv4Addr, path::Path, sync::Arc};
use time::{Duration, OffsetDateTime};
use tokio_rustls::{
    rustls::{
        self,
        pki_types::{CertificateDer, PrivatePkcs8KeyDer},
    },
    TlsAcceptor,
};

#[derive(Serialize, Deserialize)]
struct Identity {
    ip: Ipv4Addr,
    expires: i64,
    root: Vec<u8>,
    leaf: Vec<u8>,
    key: Vec<u8>,
}
fn generate(ip: Ipv4Addr) -> Result<Identity, rcgen::Error> {
    let now = OffsetDateTime::now_utc();
    let mut ca = CertificateParams::new(Vec::new())?;
    ca.is_ca = IsCa::Ca(BasicConstraints::Constrained(0));
    ca.not_before = now - Duration::days(1);
    ca.not_after = now + Duration::days(365);
    ca.distinguished_name.push(
        DnType::CommonName,
        format!("VEGA Local Display {}", uuid::Uuid::new_v4().simple()),
    );
    ca.key_usages = vec![KeyUsagePurpose::KeyCertSign, KeyUsagePurpose::CrlSign];
    let signing = KeyPair::generate()?;
    let root = ca.self_signed(&signing)?.der().to_vec();
    let mut leaf = CertificateParams::new(vec![ip.to_string()])?;
    leaf.not_before = ca.not_before;
    leaf.not_after = ca.not_after;
    leaf.distinguished_name
        .push(DnType::CommonName, format!("VEGA {ip}"));
    leaf.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
    leaf.key_usages = vec![KeyUsagePurpose::DigitalSignature];
    leaf.use_authority_key_identifier_extension = true;
    let key = KeyPair::generate()?;
    let cert = leaf.signed_by(&key, &Issuer::new(ca, signing))?;
    Ok(Identity {
        ip,
        expires: leaf.not_after.unix_timestamp(),
        root,
        leaf: cert.der().to_vec(),
        key: key.serialize_der(),
    })
}

#[cfg(windows)]
use crate::credentials::dpapi;

fn identity(ip: Ipv4Addr, dir: &Path) -> Result<Identity, &'static str> {
    let create = || generate(ip).map_err(|_| "生成本机证书失败");
    if ip.is_loopback() {
        return create();
    }
    #[cfg(not(windows))]
    {
        let _ = dir;
        Err("私网共享主机仅支持 Windows")
    }
    #[cfg(windows)]
    {
        use std::{fs, io::Write};
        let err = "无法读取或保存本机 TLS 身份";
        fs::create_dir_all(dir).map_err(|_| err)?;
        let path = dir.join(format!("{ip}.dpapi"));
        let mut expired = false;
        match fs::read(&path) {
            Ok(mut data) => {
                let id: Identity =
                    serde_json::from_slice(&dpapi(&mut data, false)?).map_err(|_| err)?;
                if id.ip != ip {
                    return Err(err);
                }
                if id.expires > OffsetDateTime::now_utc().unix_timestamp() + 3600 {
                    return Ok(id);
                }
                expired = true;
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
            Err(_) => return Err(err),
        }
        let id = create()?;
        let blob = dpapi(&mut serde_json::to_vec(&id).map_err(|_| err)?, true)?;
        if expired {
            fs::rename(
                &path,
                dir.join(format!("{ip}.{}.expired", uuid::Uuid::new_v4())),
            )
            .map_err(|_| err)?;
        }
        let mut file = fs::File::create_new(&path).map_err(|_| err)?;
        file.write_all(&blob)
            .and_then(|_| file.sync_all())
            .map_err(|_| err)?;
        Ok(id)
    }
}

pub(super) struct Credentials {
    pub acceptor: TlsAcceptor,
    pub public_root: Vec<u8>,
    pub fingerprint: String,
}
pub(super) fn prepare(ip: Ipv4Addr, dir: &Path) -> Result<Credentials, &'static str> {
    let id = identity(ip, dir)?;
    let config = rustls::ServerConfig::builder_with_provider(Arc::new(
        rustls::crypto::aws_lc_rs::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .map_err(|_| "TLS 协议初始化失败")?
    .with_no_client_auth()
    .with_single_cert(
        vec![CertificateDer::from(id.leaf)],
        PrivatePkcs8KeyDer::from(id.key).into(),
    )
    .map_err(|_| "本机 TLS 证书无效")?;
    Ok(Credentials {
        acceptor: TlsAcceptor::from(Arc::new(config)),
        fingerprint: format!("{:X}", Sha256::digest(&id.root)),
        public_root: id.root,
    })
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;
    #[test]
    fn protected_leaf_reuses_only_its_own_address() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let ip = Ipv4Addr::new(192, 168, 1, 36);
        let a = identity(ip, &dir).unwrap();
        let b = identity(ip, &dir).unwrap();
        assert_eq!(a.root, b.root);
        assert_eq!(a.leaf, b.leaf);
        let data = std::fs::read(dir.join(format!("{ip}.dpapi"))).unwrap();
        assert!(!data.windows(a.key.len()).any(|w| w == a.key));
        std::fs::remove_dir_all(dir).unwrap();
    }
}
