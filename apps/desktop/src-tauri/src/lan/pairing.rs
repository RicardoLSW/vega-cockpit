//! Live sessions are ephemeral. Only explicitly approved device verifiers persist.
use crate::telemetry::Deck;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::time::{Duration, Instant};
use std::{fs, path::PathBuf};
use uuid::Uuid;

const TTL: Duration = Duration::from_secs(120);
const LIMIT: usize = 8;
const SESSION: Duration = Duration::from_secs(8 * 3600);
const STORAGE_ERROR: &str = "无法更新已记住的设备，请检查本机目录";

#[derive(Serialize, Deserialize)]
struct Trusted {
    digest: String,
    label: String,
    proof: String,
}

fn verifier(value: &str) -> String {
    format!("{:x}", Sha256::digest(value.as_bytes()))
}
fn secret() -> String {
    Uuid::new_v4().simple().to_string()
}
fn digits() -> String {
    format!("{:08}", Uuid::new_v4().as_u128() % 100_000_000)
}

pub(super) struct Ticket {
    pub token: String,
    pub code: String,
    deadline: Instant,
    attempts: u8,
}
#[derive(Clone, Serialize)]
pub(super) struct Device {
    pub id: String,
    pub label: &'static str,
    pub proof: String,
    pub approved: bool,
    pub capable: bool,
    pub manual: bool,
    pub remember: bool,
    #[serde(skip)]
    digest: Option<String>,
    #[serde(skip)]
    pub screen: String,
    #[serde(skip)]
    pub stream: std::sync::Weak<Deck>,
    pub panel: String,
    pub revision: u32,
    pub online: bool,
    #[serde(skip)]
    key: String,
    #[serde(skip)]
    v3: bool,
    #[serde(skip)]
    pub deadline: Instant,
    #[serde(skip)]
    seen: Instant,
}
impl Device {
    pub fn revoke(&self) {
        if let Some(stream) = self.stream.upgrade() {
            stream.revoke();
        }
    }
}
#[derive(Default)]
pub(super) struct Book {
    pub host: std::sync::Weak<crate::host::Host>,
    pub feed: std::sync::Weak<crate::telemetry::Feed>,
    pub devices: Vec<Device>,
    pub ticket: Option<Ticket>,
    pub directory: Option<PathBuf>,
}
impl Book {
    pub fn cockpit_ready(&self) -> bool {
        self.feed.upgrade().is_some() && self.host.upgrade().is_some()
    }
    pub fn prune(&mut self, now: Instant) {
        if self.ticket.as_ref().is_some_and(|t| t.deadline <= now) {
            self.ticket = None;
        }
        self.devices.retain_mut(|d| {
            if d.deadline > now {
                return true;
            }
            d.revoke();
            d.stream = Default::default();
            d.key.clear();
            d.screen.clear();
            d.manual = false;
            d.approved && d.remember
        });
        for slot in &mut self.devices {
            slot.online = slot.deadline > now
                && now.saturating_duration_since(slot.seen) < Duration::from_secs(4);
        }
    }
    pub fn remaining(&self, now: Instant) -> u64 {
        self.ticket.as_ref().map_or(0, |t| {
            t.deadline.saturating_duration_since(now).as_secs() + 1
        })
    }
    pub fn issue(&mut self, now: Instant) -> Result<&Ticket, &'static str> {
        self.prune(now);
        if self.devices.len() >= LIMIT {
            return Err("最多同时配对 8 台，请先移除一台设备");
        }
        self.ticket = Some(Ticket {
            token: secret(),
            code: digits(),
            deadline: now + TTL,
            attempts: 5,
        });
        Ok(self.ticket.as_ref().unwrap())
    }
    pub fn claim(&mut self, value: &str, class: &str, now: Instant) -> Result<String, ()> {
        self.claim_for(value, class, now, None)
    }
    pub fn claim_for(
        &mut self,
        value: &str,
        class: &str,
        now: Instant,
        screen: Option<&str>,
    ) -> Result<String, ()> {
        self.prune(now);
        let t = self.ticket.as_mut().ok_or(())?;
        if value != t.token && value != t.code {
            t.attempts -= 1;
            if t.attempts == 0 {
                self.ticket = None;
            }
            return Err(());
        }
        self.ticket = None;
        self.insert(class, now, screen, None)
    }

    // A request only creates a pending screen. No data, actions, or trust
    // until the owner confirms the matching proof on the private pipe.
    pub fn request(
        &mut self,
        class: &str,
        screen: &str,
        remember: bool,
        now: Instant,
    ) -> Result<(String, Option<String>), ()> {
        self.prune(now);
        if screen.is_empty() || self.devices.iter().any(|d| !d.approved) {
            return Err(());
        }
        let token = remember.then(secret);
        let key = self.insert(class, now, Some(screen), token.as_deref().map(verifier))?;
        Ok((key, token))
    }

    fn insert(
        &mut self,
        class: &str,
        now: Instant,
        screen: Option<&str>,
        digest: Option<String>,
    ) -> Result<String, ()> {
        if self.devices.len() >= LIMIT {
            return Err(());
        }
        let key = secret();
        let label = match class {
            "phone" => "手机",
            "tablet" => "平板",
            _ => "浏览器",
        };
        self.devices.push(Device {
            id: secret(),
            key: key.clone(),
            v3: screen.is_some(),
            capable: screen.is_some_and(|s| !s.is_empty()) && self.cockpit_ready(),
            manual: false,
            remember: digest.is_some(),
            digest,
            screen: screen.unwrap_or_default().to_owned(),
            stream: Default::default(),
            label,
            proof: digits()[..6].to_owned(),
            approved: false,
            panel: "resume".into(),
            revision: 0,
            deadline: now + TTL,
            seen: now,
            online: true,
        });
        Ok(key)
    }
    // One small record per device, scoped to this TLS identity. Files contain
    // neither the reusable cookie nor the active screen key or action tickets.
    pub fn load_trusted(&mut self, dir: PathBuf, now: Instant) -> Result<(), &'static str> {
        fs::create_dir_all(&dir).map_err(|_| STORAGE_ERROR)?;
        for entry in fs::read_dir(&dir).map_err(|_| STORAGE_ERROR)? {
            let path = entry.map_err(|_| STORAGE_ERROR)?.path();
            if path.extension().is_none_or(|ext| ext != "json") {
                continue;
            }
            let bytes = fs::read(&path).map_err(|_| STORAGE_ERROR)?;
            let record: Trusted = serde_json::from_slice(&bytes).map_err(|_| STORAGE_ERROR)?;
            if record.digest.len() != 64
                || !record.digest.bytes().all(|c| c.is_ascii_hexdigit())
                || path.file_stem() != Some(record.digest.as_ref())
                || record.proof.len() != 6
                || !record.proof.bytes().all(|c| c.is_ascii_digit())
            {
                return Err(STORAGE_ERROR);
            }
            let class = match record.label.as_str() {
                "手机" => "phone",
                "平板" => "tablet",
                _ => "browser",
            };
            self.insert(class, now, Some(""), Some(record.digest))
                .map_err(|_| STORAGE_ERROR)?;
            let d = self.devices.last_mut().unwrap();
            d.proof = record.proof;
            d.approved = true;
            d.online = false;
            d.deadline = now;
        }
        self.directory = Some(dir);
        Ok(())
    }

    pub fn resume(&mut self, token: &str, screen: &str, now: Instant) -> Result<String, ()> {
        if token.len() != 32 || screen.is_empty() {
            return Err(());
        }
        let digest = verifier(token);
        let d = self
            .devices
            .iter_mut()
            .find(|d| d.approved && d.digest.as_ref() == Some(&digest))
            .ok_or(())?;
        d.revoke();
        d.stream = Default::default();
        d.key = secret();
        d.screen = screen.to_owned();
        d.seen = now;
        d.online = true;
        d.manual = true;
        d.capable = true;
        d.deadline = now + SESSION;
        d.revision += 1;
        Ok(d.key.clone())
    }

    pub fn lookup(&mut self, key: &str, now: Instant) -> Option<Device> {
        self.lookup_for(key, now, false)
    }
    pub fn cockpit(&mut self, key: &str, now: Instant) -> Option<Device> {
        self.lookup_for(key, now, true)
    }
    fn lookup_for(&mut self, key: &str, now: Instant, v3: bool) -> Option<Device> {
        self.prune(now);
        let d = self
            .devices
            .iter_mut()
            .find(|d| d.deadline > now && d.key == key && d.v3 == v3)?;
        d.seen = now;
        d.online = true;
        Some(d.clone())
    }
    pub fn change(
        &mut self,
        id: &str,
        action: &str,
        panel: &str,
        now: Instant,
    ) -> Result<(), &'static str> {
        self.prune(now);
        let idx = self
            .devices
            .iter()
            .position(|d| d.id == id)
            .ok_or("该配对已过期或已撤销")?;
        if action == "remove" {
            let d = &self.devices[idx];
            if let Some(hash) = d.digest.as_ref().filter(|_| d.approved) {
                let path = self
                    .directory
                    .as_ref()
                    .ok_or(STORAGE_ERROR)?
                    .join(format!("{hash}.json"));
                if let Err(err) = fs::remove_file(path) {
                    if err.kind() != std::io::ErrorKind::NotFound {
                        return Err(STORAGE_ERROR);
                    }
                }
            }
            self.devices.remove(idx).revoke();
            return Ok(());
        }
        let d = &mut self.devices[idx];
        let grant = action == "grant" && d.capable && !d.approved;
        let legacy = action == "approve" && !d.capable && !d.approved && !d.remember;
        // Resume/follow are targeting modes, not additional stations.
        let panel_ok = matches!(
            panel,
            "resume" | "follow" | "flight" | "combat" | "engineering" | "perf"
        ) || (!d.v3 && matches!(panel, "quantum" | "mission" | "life"));
        if !(grant || legacy || action == "assign" && d.approved) || !panel_ok {
            return Err("不可用的面板或操作");
        }
        // Explicit desktop confirmation binds all V3 stations to one device
        // session. Legacy display-only approval must not upgrade an old cookie.
        if grant {
            if let Some(hash) = &d.digest {
                let dir = self.directory.as_ref().ok_or(STORAGE_ERROR)?;
                let data = serde_json::to_vec(&Trusted {
                    digest: hash.clone(),
                    label: d.label.into(),
                    proof: d.proof.clone(),
                })
                .map_err(|_| STORAGE_ERROR)?;
                let temp = dir.join(format!("{}.tmp", secret()));
                fs::write(&temp, data)
                    .and_then(|_| fs::rename(&temp, dir.join(format!("{hash}.json"))))
                    .map_err(|_| STORAGE_ERROR)?;
            }
            d.manual = true;
        }
        if !d.approved {
            d.deadline = now + SESSION;
        }
        d.approved = true;
        d.panel = panel.to_owned();
        d.revision += 1;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn remembered_pair_requires_grant_and_rotates_sessions_across_host_restart() {
        let dir = std::env::temp_dir().join(secret());
        let now = Instant::now();
        let mut book = Book::default();
        book.load_trusted(dir.clone(), now).unwrap();
        let (key, trust) = book.request("tablet", "first", true, now).unwrap();
        let trust = trust.unwrap();
        assert!(book.request("phone", "second", false, now).is_err());
        assert!(book.resume(&trust, "second", now).is_err());
        let id = book.cockpit(&key, now).unwrap().id;
        book.devices[0].capable = true;
        for panel in ["archive", "deck", "quantum", "mission", "life"] {
            assert!(book.change(&id, "grant", panel, now).is_err());
        }
        book.change(&id, "grant", "resume", now).unwrap();
        for panel in [
            "flight",
            "combat",
            "engineering",
            "perf",
            "follow",
            "resume",
        ] {
            book.change(&id, "assign", panel, now).unwrap();
        }
        for panel in ["archive", "deck", "quantum", "mission", "life"] {
            assert!(book.change(&id, "assign", panel, now).is_err());
        }
        let file = std::fs::read_dir(&dir)
            .unwrap()
            .next()
            .unwrap()
            .unwrap()
            .path();
        let saved = std::fs::read_to_string(file).unwrap();
        assert!(!saved.contains(&trust) && !saved.contains(&key));
        assert!(!serde_json::to_string(&book.devices)
            .unwrap()
            .contains(&trust));
        let fresh = book.resume(&trust, "second", now).unwrap();
        assert!(book.cockpit(&key, now).is_none());
        assert_eq!(book.cockpit(&fresh, now).unwrap().screen, "second");
        let expired = now + SESSION;
        assert!(book.cockpit(&fresh, expired).is_none());
        assert!(book.devices[0].key.is_empty());
        assert!(!book.devices[0].manual);
        assert!(book.resume(&trust, "after-expiry", expired).is_ok());
        let mut restarted = Book::default();
        restarted.load_trusted(dir.clone(), now).unwrap();
        assert!(restarted.cockpit(&fresh, now).is_none());
        assert!(restarted.resume(&secret(), "third", now).is_err());
        let live = restarted.resume(&trust, "third", now).unwrap();
        let slot = restarted.cockpit(&live, now).unwrap();
        assert!(slot.approved && slot.manual);
        restarted.change(&slot.id, "remove", "", now).unwrap();
        assert!(restarted.resume(&trust, "third", now).is_err());
        let mut cleared = Book::default();
        cleared.load_trusted(dir.clone(), now).unwrap();
        assert!(cleared.devices.is_empty());
        std::fs::remove_dir(dir).unwrap();
    }

    #[test]
    fn tickets_are_single_use_and_approval_is_desktop_only() {
        let mut book = Book::default();
        let now = Instant::now();
        let code = book.issue(now).unwrap().code.clone();
        let key = book.claim(&code, "phone", now).unwrap();
        assert!(book.claim(&code, "phone", now).is_err());
        let slot = book.lookup(&key, now).unwrap();
        assert!(!slot.approved);
        assert!(book.change(&slot.id, "grant", "resume", now).is_err());
        let code = book.issue(now).unwrap().code.clone();
        let old = book.claim_for(&code, "browser", now, Some("")).unwrap();
        let prior = book.cockpit(&old, now).unwrap();
        assert!(!prior.capable);
        assert!(book.change(&prior.id, "grant", "resume", now).is_err());
        let id = slot.id.clone();
        assert!(book.change(&id, "approve", "deck", now).is_err());
        book.change(&id, "approve", "engineering", now).unwrap();
        assert!(book.lookup(&key, now).unwrap().approved);
        book.change(&id, "remove", "", now).unwrap();
        assert!(book.lookup(&key, now).is_none());
    }
    #[test]
    fn legacy_approval_also_ends_with_the_session_deadline() {
        let mut book = Book::default();
        let now = Instant::now();
        let code = book.issue(now).unwrap().code.clone();
        let key = book.claim(&code, "browser", now).unwrap();
        let id = book.lookup(&key, now).unwrap().id;
        book.change(&id, "approve", "resume", now).unwrap();
        assert!(book
            .lookup(&key, now + Duration::from_secs(8 * 3600))
            .is_none());
    }

    #[test]
    fn expired_replaced_and_exhausted_tickets_fail_closed() {
        let mut b = Book::default();
        let now = Instant::now();
        let original = b.issue(now).unwrap().token.clone();
        let second = b.issue(now).unwrap().token.clone();
        assert!(b.claim(&original, "phone", now).is_err());
        for _ in 0..5 {
            assert!(b.claim("invalid", "phone", now).is_err());
        }
        assert!(b.claim(&second, "phone", now).is_err());
        let late = now + Duration::from_secs(121);
        let key = b.issue(now).unwrap().token.clone();
        assert!(b.claim(&key, "phone", late).is_err());
        let key = b.issue(late).unwrap().token.clone();
        let cookie = b.claim(&key, "tablet", late).unwrap();
        assert!(b.lookup(&cookie, late + Duration::from_secs(121)).is_none());
    }
}
