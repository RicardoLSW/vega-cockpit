//! Pairing state is scoped to a single server session.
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
#[derive(Clone, Serialize)]
pub(super) struct Device {
    pub id: String,
    pub label: &'static str,
    pub proof: String,
    pub approved: bool,
    pub panel: String,
    pub revision: u32,
    pub online: bool,
    #[serde(skip)]
    key: String,
    #[serde(skip)]
    v3: bool,
    #[serde(skip)]
    deadline: Instant,
    #[serde(skip)]
    seen: Instant,
}
#[derive(Default)]
pub(super) struct Book {
    pub devices: Vec<Device>,
    pub ticket: Option<Ticket>,
}
impl Book {
    pub fn prune(&mut self, now: Instant) {
        if self.ticket.as_ref().is_some_and(|t| t.deadline <= now) {
            self.ticket = None;
        }
        self.devices.retain(|d| d.approved || d.deadline > now);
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
        self.claim_for(value, class, now, false)
    }
    pub fn claim_for(
        &mut self,
        value: &str,
        class: &str,
        now: Instant,
        v3: bool,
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
            v3,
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
            self.devices.remove(idx);
            return Ok(());
        }
        let d = &mut self.devices[idx];
        if !matches!((action, d.approved), ("approve", false) | ("assign", true))
            || !matches!(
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
            )
        {
            return Err("不可用的只读面板或操作");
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
