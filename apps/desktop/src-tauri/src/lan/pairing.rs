//! Pairing state is scoped to a single server session.
use crate::telemetry::Deck;
use serde::Serialize;
use std::time::{Duration, Instant};
use uuid::Uuid;

const TTL: Duration = Duration::from_secs(120);
const LIMIT: usize = 8;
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
#[derive(Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum History {
    Unavailable,
    Locked,
    Requested,
    Denied,
    Revoked,
    View,
    Manage,
}
impl History {
    pub fn allows(self, write: bool) -> bool {
        self == Self::Manage || (!write && self == Self::View)
    }
}

#[derive(Clone, Serialize)]
pub(super) struct Device {
    pub id: String,
    pub label: &'static str,
    pub proof: String,
    pub approved: bool,
    pub capable: bool,
    pub manual: bool,
    pub history: History,
    pub history_revision: u32,
    #[serde(skip)]
    pub history_slots: std::sync::Arc<tokio::sync::Semaphore>,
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
}
impl Book {
    pub fn prune(&mut self, now: Instant) {
        if self.ticket.as_ref().is_some_and(|t| t.deadline <= now) {
            self.ticket = None;
        }
        self.devices.retain(|d| {
            if d.deadline > now || (d.approved && !d.v3) {
                return true;
            }
            d.revoke();
            false
        });
        for slot in &mut self.devices {
            slot.online = now.saturating_duration_since(slot.seen) < Duration::from_secs(4);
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
            capable: screen.is_some_and(|s| !s.is_empty()) && self.feed.upgrade().is_some(),
            manual: false,
            history: if screen.is_some_and(|v| !v.is_empty()) && self.host.upgrade().is_some() {
                History::Locked
            } else {
                History::Unavailable
            },
            history_revision: 0,
            history_slots: std::sync::Arc::new(tokio::sync::Semaphore::new(2)),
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
            .find(|d| d.key == key && d.v3 == v3)?;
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
            self.devices.remove(idx).revoke();
            return Ok(());
        }
        let d = &mut self.devices[idx];
        if action.starts_with("history_") {
            if !d.approved || d.history == History::Unavailable {
                return Err("请先用新版客户端完成配对");
            }
            d.history = match action {
                "history_request"
                    if matches!(
                        d.history,
                        History::Locked | History::Denied | History::Revoked
                    ) =>
                {
                    History::Requested
                }
                "history_view" => History::View,
                "history_manage" => History::Manage,
                "history_revoke" if d.history == History::Requested => History::Denied,
                "history_revoke" if d.history.allows(false) => History::Revoked,
                _ => return Err("不可用的历史授权"),
            };
            // Do not reset the current panel or its independent 07 lease.
            d.history_revision += 1;
            return Ok(());
        }
        let grant = action == "grant" && d.capable && !d.approved;
        if !(grant || matches!((action, d.approved), ("approve", false) | ("assign", true)))
            || !(d.v3 && matches!(panel, "deck" | "archive")
                || matches!(
                    panel,
                    "resume"
                        | "follow"
                        | "flight"
                        | "combat"
                        | "engineering"
                        | "quantum"
                        | "mission"
                        | "life"
                        | "perf"
                ))
        {
            return Err("不可用的面板或操作");
        }
        // Pairing or an old display approval alone can never grant a control session.
        if grant {
            d.manual = true;
        }
        if !d.approved {
            d.deadline = now + Duration::from_secs(8 * 3600);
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
