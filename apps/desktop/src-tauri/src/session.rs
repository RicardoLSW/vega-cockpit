//! SC 5.0.4 session reducer. No timers, window handles, storage or game calls.
//! Keep optional parent messages optional: a missing ship is not a zero-speed ship.
use crate::{archive::Recording, telemetry::v1::*};
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::HashMap;

#[derive(Serialize, Default)]
struct Face {
    name: &'static str,
    value: Option<f64>,
    low: bool,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
struct State {
    time: Option<i64>,
    game: Option<i32>,
    menu: Option<bool>,
    key: Option<String>,
    seat: Option<String>,
    role: Option<i32>,
    movement: Option<i32>,
    seated: bool,
    turret: bool,
    pilot: bool,
    down: bool,
    aid: Option<&'static str>,
    scene: u64,
    approach: bool,
    sink_warning: bool,
    gear: Option<i32>,
    landed: Option<bool>,
    radar: Option<f64>,
    altitude: Option<f64>,
    vertical: Option<f64>,
    speed: Option<f64>,
    g: Option<f64>,
    hull: Option<f64>,
    shield: Option<f64>,
    shield_paused: bool,
    recovery: Option<f64>,
    faces: Vec<Face>,
    missile: Option<bool>,
    hit: Option<bool>,
    prox: Option<bool>,
    hydrogen: Option<f64>,
    quantum: Option<f64>,
    decoy: Option<u64>,
    noise: Option<u64>,
    phase: Option<i32>,
    destination: Option<String>,
    eta: Option<f64>,
    contract: Option<ContractDetails>,
    revision: Option<u32>,
    uec: Option<String>,
    health: Option<f64>,
    oxygen: Option<f64>,
    heart: Option<f64>,
    intoxication: Option<i32>,
    breathable: Option<bool>,
    #[serde(flatten)]
    display: Value,
}

fn finite(n: f32) -> Option<f64> {
    n.is_finite().then_some(n.into())
}
fn altitude(n: f32) -> Option<f64> {
    finite(n).filter(|v| v.abs() < 1_000_000.)
}
fn pct(n: f32) -> Option<f64> {
    (0.0..=1.0).contains(&n).then_some(f64::from(n) * 100.)
}
fn gauge(g: &Gauge) -> Option<f64> {
    (g.max > 0. && g.max.is_finite())
        .then(|| pct(g.current / g.max))
        .flatten()
}
fn warning(n: i32) -> Option<bool> {
    match n {
        1 => Some(false),
        3..=6 => Some(true),
        _ => None,
    }
}
fn binary(n: i32, yes: i32, no: i32) -> Option<bool> {
    (n == yes || n == no).then_some(n == yes)
}
fn label(primary: &str, fallback: &str) -> Option<String> {
    let text = if primary.is_empty() {
        fallback
    } else {
        primary
    };
    (!text.is_empty()).then(|| text.to_owned())
}
fn place(loc: &LocationName) -> Option<String> {
    label(&loc.display_name, &loc.id)
}

impl State {
    fn from_frame(raw: &TelemetryStreamResponse) -> Self {
        let game = raw.game.as_ref();
        let actor = raw
            .actor
            .as_ref()
            .filter(|_| !matches!(game.map(|g| g.state), Some(1 | 2)));
        let a = actor.and_then(|a| a.state.as_ref());
        let vit = actor.and_then(|a| a.vitals.as_ref());
        let env = actor.and_then(|a| a.environment.as_ref());
        let loc = a.and_then(|a| a.location.as_ref());
        let contract = a.and_then(|a| a.tracked_contract.as_ref());
        let seated = a.is_some_and(|a| a.locomotion == 3);
        let v = raw
            .vehicle
            .as_ref()
            .filter(|_| seated)
            .and_then(|v| v.state.as_ref());
        let mode = v.and_then(|v| v.master_mode.as_ref()).map(|m| m.mode);
        let f = v.and_then(|v| v.flight.as_ref());
        let i = f.and_then(|f| f.instruments.as_ref());
        let flight = f.and_then(|f| f.state.as_ref());
        let gear = flight.and_then(|s| s.gear);
        let x = f.and_then(|f| f.settings.as_ref());
        let doors = v.and_then(|v| v.doors.as_ref());
        let ann = v.and_then(|v| v.annunciators.as_ref());
        let q = v.and_then(|v| v.quantum_travel.as_ref());
        let phase = q.map(|q| q.state);
        let travel = q.filter(|q| q.state == 4);
        let shields = v.and_then(|v| v.shields.as_ref());
        let faces = shields.map_or(&[][..], |s| s.faces.as_slice());
        let names: &[&str] = match faces.len() {
            1 => &["全向"],
            2 => &["前", "后"],
            4 => &["前", "后", "左", "右"],
            _ => &[],
        };
        let weapons = raw.weapons.as_ref().filter(|_| seated);
        let stock = |kind| {
            weapons.and_then(|w| {
                w.countermeasures
                    .iter()
                    .filter(|p| p.r#type == kind)
                    .map(|p| u64::from(p.amount))
                    .reduce(|a, b| a + b)
            })
        };
        let coupled = x.and_then(|x| x.ifcs_coupled.as_ref());
        let limit = x.and_then(|x| x.ifcs_speed_limiter.as_ref());
        let gsafe = x.and_then(|x| x.ifcs_g_safe.as_ref());
        // Pass-through fields stay out of the accumulator and SQLite. LAN has its own allowlist.
        let display = json!({
            "tracking":contract.is_some(),
            "mode":match mode {Some(1)=>Some("NAV"),Some(2)=>Some("SCM"),Some(3)=>Some("隐身"),_=>None},
            "ship":v.and_then(|v|label(&v.name,&v.class_name)),
            "debug":game.and_then(|g|g.debug.as_ref()),
            "heading":i.map(|i|i.heading),"density":i.map(|i|i.atmospheric_density),
            "boost":i.and_then(|i|i.boost.as_ref()).and_then(|b|pct(b.reserves)),
            "turretNight":raw.turret.as_ref().filter(|_|seated).map(|t|t.light_amplification),
            "power":v.and_then(|v|v.power.as_ref()).map_or_else(||json!({}),|p|json!(p)),
            "indicators":ann.map_or_else(||json!({}),|a|json!(a)),
            "weapons":weapons.map_or(&[][..],|w|w.weapons.as_slice()),
            "preset":weapons.map(|w|if w.preset_name.is_empty(){format!("#{}",u64::from(w.preset_index)+1)}else{w.preset_name.clone()}),
            "switches":{
                "gear":gear.and_then(|n|binary(n,3,1)), "doors":doors.and_then(|d|binary(d.open_state,1,2)),
                "lock":doors.and_then(|d|binary(d.lock_state,2,1)),"lights":v.map(|v|v.lights_enabled),
                "cruise":x.and_then(|x|x.ifcs_cruise_mode.as_ref()).map(|s|s.active),
                "coupled":coupled.map(|s|s.active),"night":x.map(|x|x.flight_light_amplification),
                "gsafe":gsafe.map(|s|s.active),"limit":limit.map(|s|s.active)
            },
            "disabled":{"coupled":coupled.is_some_and(|s|!s.enabled),"gsafe":gsafe.is_some_and(|s|!s.enabled),"limit":limit.is_some_and(|s|!s.enabled)},
            "spool":q.and_then(|q|pct(q.spool_ratio)),"calibration":q.and_then(|q|pct(q.calibration_ratio)),
            "remaining":travel.and_then(|q|q.remaining_distance_m),
            "path":loc.into_iter().flat_map(|l|&l.hierarchy).filter_map(place).collect::<Vec<_>>(),
            "jurisdiction":loc.and_then(|l|l.jurisdiction.as_ref()).and_then(place),"safe":loc.map(|l|l.armistice_zone),
            "player":a.map(|a|&a.player_name),"crime":a.map(|a|a.crime_stat),
            "food":vit.and_then(|v|v.hunger.as_ref()).and_then(gauge),"water":vit.and_then(|v|v.thirst.as_ref()).and_then(gauge),
            "temperature":vit.and_then(|v|v.body_temperature.as_ref()).map(|g|g.current),
            "pressure":vit.map(|v|v.pressure),"gravity":vit.map(|v|v.gravity),
            "external":env.map(|e|e.external_temperature),"radiation":env.map(|e|e.ambient_radiation_rate),
            "feedback":actor.and(raw.force_feedback.as_ref())
        });
        Self {
            time: raw.header.as_ref().map(|h| h.game_time_unix_ms),
            game: game.map(|g| g.state),
            menu: game.map(|g| g.menu_open),
            key: v.and_then(|v| label(&v.class_name, &v.name)),
            seat: a.map(|a| a.seat_name.clone()),
            role: a.map(|a| a.crew_role),
            movement: a.map(|a| a.locomotion),
            seated,
            turret: seated && (raw.turret.is_some() || a.is_some_and(|a| a.crew_role == 2)),
            pilot: v.is_some() && a.is_some_and(|a| a.crew_role == 1),
            gear,
            landed: flight.map(|s| s.is_landed),
            radar: i.and_then(|i| altitude(i.radar_altitude)),
            altitude: i.and_then(|i| i.altitude).and_then(altitude),
            speed: i.and_then(|i| finite(i.speed)),
            vertical: i.and_then(|i| finite(i.vertical_speed_indicator)),
            g: i.and_then(|i| i.g_meter.as_ref())
                .and_then(|g| finite(g.current)),
            hull: v.and_then(|v| v.health).and_then(pct),
            shield: shields.and_then(|s| pct(s.level)),
            faces: names
                .iter()
                .zip(faces)
                .map(|(name, value)| Face {
                    name,
                    value: pct(*value),
                    low: false,
                })
                .collect(),
            shield_paused: mode == Some(1)
                || seated && a.and_then(|a| a.operator_mode) == Some(8)
                || matches!(phase, Some(3 | 4)),
            missile: ann.and_then(|a| warning(a.misl)),
            hit: ann.and_then(|a| warning(a.hit)),
            prox: ann.and_then(|a| warning(a.prox)),
            hydrogen: i.and_then(|i| pct(i.hydrogen_fuel)),
            quantum: i.and_then(|i| i.quantum_fuel).and_then(pct),
            decoy: stock(1),
            noise: stock(2),
            phase,
            destination: q.and_then(|q| q.destination.as_ref()).and_then(place),
            eta: travel.and_then(|q| q.eta_seconds).and_then(finite),
            contract: contract.and_then(|c| c.details.clone()),
            revision: contract.map(|c| c.revision),
            uec: a.map(|a| a.uec_balance.to_string()),
            health: vit.and_then(|v| v.health.as_ref()).and_then(gauge),
            oxygen: vit.and_then(|v| v.oxygen.as_ref()).and_then(gauge),
            heart: vit.and_then(|v| finite(v.heart_rate)),
            intoxication: vit.map(|v| v.intoxication_level),
            breathable: env.map(|e| e.breathable_atmosphere),
            display,
            ..Default::default()
        }
    }
    fn station(&self, actor: bool, defend: bool) -> &'static str {
        if matches!(self.game, Some(1 | 2)) || !actor {
            "perf"
        } else if self.down {
            "life"
        } else if self.turret || defend {
            "combat"
        } else if !self.seated {
            "life"
        } else if self.in_quantum() {
            "quantum"
        } else {
            "flight"
        }
    }
    fn landing(&self) -> bool {
        self.game == Some(3)
            && self.menu == Some(false)
            && self.pilot
            && !self.turret
            && !self.down
            && matches!(self.gear, Some(2 | 3))
            && !self.in_quantum()
    }
    fn in_quantum(&self) -> bool {
        matches!(self.phase, Some(3 | 4))
    }
    fn airborne(&self) -> bool {
        self.landing()
            && self.landed == Some(false)
            && self.radar.is_some_and(|r| r >= 0.)
            && self.vertical.is_some()
    }
    fn fast(&self) -> bool {
        self.airborne() && self.radar <= Some(30.) && self.vertical <= Some(-5.)
    }
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
struct Stats {
    online: f64,
    flight: f64,
    distance: Option<f64>,
    max_speed: Option<f64>,
    peak: Option<f64>,
    hydrogen: Option<f64>,
    quantum: Option<f64>,
    missiles: u64,
    decoy: Option<u64>,
    noise: Option<u64>,
    uec: Option<String>,
    legs: Vec<Leg>,
}
#[derive(Serialize)]
struct Leg {
    time: i64,
    seconds: f64,
}

#[derive(Clone, Serialize)]
pub struct Notice {
    time: i64,
    text: String,
    alarm: bool,
}

#[derive(Serialize)]
pub struct Snapshot {
    // Only the current frame's edges, never a slice of the private log.
    #[serde(skip)]
    pub notices: Vec<Notice>,
    state: State,
    alarms: Vec<String>,
    view: &'static str,
    trip: Option<f64>,
    pub status: &'static str,
    stats: Stats,
    history: Vec<Value>,
    incident: Vec<Value>,
    log: Vec<Value>,
    dropped: usize,
}

struct Injury {
    dead: bool,
    minimum: Option<f64>,
    stable: Option<i64>,
}
#[derive(Default)]
struct Continuity {
    sequence: Option<u64>,
    injury: Option<Injury>,
    cooldown: HashMap<String, i64>,
    last_quantum: Option<i64>,
    previous_sample: Option<(i64, f64)>,
    incident_until: Option<i64>,
    ship_break: bool,
    heart_break: bool,
    recovered_at: Option<i64>,
}
pub struct Session {
    pub snapshot: Snapshot,
    track: Continuity,
}
impl Default for Session {
    fn default() -> Self {
        Self {
            snapshot: Snapshot {
                state: State::from_frame(&Default::default()),
                alarms: vec![],
                notices: vec![],
                view: "perf",
                trip: None,
                status: "connecting",
                stats: Stats::default(),
                history: vec![],
                incident: vec![],
                log: vec![],
                dropped: 0,
            },
            track: Continuity::default(),
        }
    }
}

#[derive(PartialEq)]
pub struct Transitions {
    pub scene: u64,
    alarms: Vec<String>,
    view: &'static str,
    key: Option<String>,
    seat: Option<String>,
    role: Option<i32>,
    missile: Option<bool>,
    approach: bool,
    landed: Option<bool>,
    gear: Option<i32>,
}
impl Snapshot {
    pub fn transitions(&self) -> Transitions {
        let s = &self.state;
        Transitions {
            scene: s.scene,
            alarms: self.alarms.clone(),
            view: self.view,
            key: s.key.clone(),
            seat: s.seat.clone(),
            role: s.role,
            missile: s.missile,
            approach: s.approach,
            landed: s.landed,
            gear: s.gear,
        }
    }
    fn notify(&mut self, time: i64, text: &str, alarm: bool) {
        self.record(if alarm { "告警" } else { "防御" }, text);
        self.notices.push(Notice {
            time,
            text: text.into(),
            alarm,
        });
    }
    pub fn record(&mut self, kind: &str, text: &str) {
        let id = self.log.len() + self.dropped + 1;
        let time = self.state.time.unwrap_or_else(crate::archive::now_ms);
        self.log
            .insert(0, json!({"id":id,"kind":kind,"text":text,"time":time}));
        if self.log.len() > 100 {
            self.log.pop();
            self.dropped += 1;
        }
    }
    pub fn recording(&self, id: i64) -> Recording {
        Recording {
            id,
            simulated: false,
            stats: json!(self.stats),
            history: self.history.clone(),
            incident: self.incident.clone(),
            log: self.log.clone(),
            dropped: self.dropped,
        }
    }
    pub fn public_input(&self) -> Value {
        json!({"state":self.state,"view":self.view,"trip":self.trip,"status":self.status,"alarms":self.alarms,"notices":self.notices})
    }
}

pub fn connection(status: &str) -> &'static str {
    match status {
        "connected" => "游戏已连接",
        "connecting" => "正在连接",
        "unauthenticated" => "口令被拒绝",
        "disconnected" => "服务未连接",
        "limited" => "服务暂时限频",
        "incompatible" => "协议不匹配",
        "stale" => "遥测过期",
        _ => "未连接游戏",
    }
}

impl Session {
    pub fn has_samples(&self) -> bool {
        !self.snapshot.history.is_empty()
    }
    pub fn new_segment(&mut self) {
        let scene = self.snapshot.state.scene.wrapping_add(1);
        *self = Self::default();
        self.snapshot.state.scene = scene;
    }
    pub fn disconnect(&mut self) {
        self.track = Continuity::default();
        let scene = self.snapshot.state.scene.wrapping_add(1);
        self.snapshot.state = State::from_frame(&Default::default());
        self.snapshot.state.scene = scene;
        self.snapshot.alarms.clear();
        self.snapshot.notices.clear();
        self.snapshot.view = "perf";
        self.snapshot.trip = None;
    }
    // True when a new bounded black-box sample is ready. Never sample a status heartbeat.
    pub fn accept(&mut self, raw: &TelemetryStreamResponse) -> bool {
        self.snapshot.notices.clear();
        let Some(header) = &raw.header else {
            return false;
        };
        let t = &mut self.track;
        if t.sequence.is_some_and(|n| n >= header.sequence) {
            return false;
        }
        let gap = t.sequence.is_some_and(|n| header.sequence - n != 1);
        t.sequence = Some(header.sequence);
        let time = header.game_time_unix_ms;
        let snap = &mut self.snapshot;
        let prev = std::mem::replace(&mut snap.state, State::from_frame(raw));
        if gap {
            let text = "采样序号跳变 · 期间可能缺少事件";
            snap.record("系统", text);
            snap.notices.push(Notice {
                time,
                text: text.into(),
                alarm: false,
            });
        }
        let elapsed = prev
            .time
            .map(|p| time.saturating_sub(p))
            .filter(|dt| !gap && (1..=2000).contains(dt));
        let was_injured = t.injury.is_some();
        let changed = actor_events(snap, t, raw, elapsed);
        let s = &mut snap.state;
        // Details are sent once per revision, not on every seat/life event.
        if s.revision.is_some() && s.revision == prev.revision && s.contract.is_none() {
            s.contract = prev.contract.clone();
        }
        // A gap breaks rate estimates, not the scene or its event queue.
        // A local read can coalesce a leave/enter pair with identical seat labels.
        let boundary = changed
            || s.game != prev.game
            || s.seated != prev.seated
            || s.key != prev.key
            || s.display["ship"] != prev.display["ship"]
            || s.seat != prev.seat
            || s.role != prev.role
            || s.movement.is_some() != prev.movement.is_some();
        let same = s.key.is_some() && elapsed.is_some() && !boundary;
        s.scene = prev.scene.wrapping_add(u64::from(boundary));
        if !same {
            t.last_quantum = None;
            t.previous_sample = None;
            snap.trip = None;
        }
        let defense = snap.stats.update(s, &prev, time, elapsed, changed, same);
        t.quantum(s, &prev, &mut snap.trip, time, same);
        if s.missile == Some(true) && (!same || prev.missile != Some(true)) {
            snap.stats.missiles += 1;
        }
        let alarms = alerts(s, &prev, same);
        let defend = s.missile == Some(true) || s.faces.iter().any(|f| f.low);
        s.approach = s.landing() && !defend;
        snap.view = s.station(raw.actor.is_some(), defend);
        t.ship_break |= !same;
        t.heart_break |= elapsed.is_none() || s.heart.is_none() || prev.heart.is_none();
        let incident =
            (s.down && !was_injured) || (same && s.hull == Some(0.) && prev.hull > Some(0.));
        let touchdown = same && s.pilot && prev.landed == Some(false) && s.landed == Some(true);
        for event in defense {
            snap.notify(time, &event, false);
        }
        if touchdown {
            snap.record("着陆", "已接地");
        }
        for text in &alarms {
            if snap.alarms.contains(text) || t.cooldown.get(text).is_some_and(|until| *until > time)
            {
                continue;
            }
            snap.notify(time, text, true);
            t.cooldown.insert(text.clone(), time.saturating_add(8000));
        }
        snap.alarms = alarms;
        t.sample(snap, time, incident)
    }
}

impl Stats {
    fn update(
        &mut self,
        s: &State,
        prev: &State,
        time: i64,
        elapsed: Option<i64>,
        changed: bool,
        same: bool,
    ) -> Vec<String> {
        let dt = elapsed.unwrap_or(0) as f64 / 1000.;
        self.online += dt;
        if elapsed.is_some() && !changed {
            if let (Some(now), Some(before)) = (&s.uec, &prev.uec) {
                let balance = |n: &str| n.parse::<i128>().unwrap_or_default();
                self.uec = Some(
                    (self.uec.as_deref().map_or(0, balance) + balance(now) - balance(before))
                        .to_string(),
                );
            }
        }
        if s.pilot && s.landed == Some(false) {
            if s.speed > self.max_speed {
                self.max_speed = s.speed;
            }
            if s.g > self.peak {
                self.peak = s.g;
            }
            if same && prev.pilot && prev.landed == Some(false) && !self.legs.is_empty() {
                self.legs[0].seconds += dt;
                self.flight += dt;
                if let Some((a, b)) = prev.speed.zip(s.speed) {
                    *self.distance.get_or_insert(0.) += (a + b) * dt / 2.;
                }
            } else {
                self.legs.insert(0, Leg { time, seconds: 0. });
                self.legs.truncate(20);
            }
        }
        let mut defense = vec![];
        if same {
            for (name, before, now, total) in [
                ("诱饵弹", prev.decoy, s.decoy, &mut self.decoy),
                ("噪声场", prev.noise, s.noise, &mut self.noise),
            ] {
                if let Some((a, b)) = before.zip(now) {
                    let used = a.saturating_sub(b);
                    *total.get_or_insert(0) += used;
                    if used > 0 {
                        defense.push(format!("{name} 减少 {used} · 余 {b}"));
                    }
                }
            }
            if let Some((a, b)) = prev.hull.zip(s.hull).filter(|(a, b)| a > b) {
                defense.push(format!("舰体下降 {:.1} 个百分点", a - b));
            }
            for (before, now, total) in [
                (prev.hydrogen, s.hydrogen, &mut self.hydrogen),
                (prev.quantum, s.quantum, &mut self.quantum),
            ] {
                if let Some((a, b)) = before.zip(now) {
                    *total.get_or_insert(0.) += (a - b).max(0.);
                }
            }
        }
        defense
    }
}

impl Continuity {
    fn quantum(
        &mut self,
        s: &mut State,
        prev: &State,
        trip: &mut Option<f64>,
        time: i64,
        same: bool,
    ) {
        let continuing = s.in_quantum() && prev.in_quantum() && s.destination == prev.destination;
        let arrival = s.phase == Some(5) && prev.phase == Some(4);
        if s.quantum.is_none() || (!continuing && s.phase != Some(5)) {
            *trip = None;
        }
        if same && (continuing || arrival) {
            if let Some((a, b)) = prev.quantum.zip(s.quantum) {
                *trip.get_or_insert(0.) += (a - b).max(0.);
            }
        }
        if s.shield_paused {
            self.last_quantum = Some(time);
        } else if matches!(s.phase, Some(1 | 2 | 5)) {
            self.last_quantum = None;
        } else {
            s.shield_paused = self
                .last_quantum
                .is_some_and(|p| time.saturating_sub(p) <= 1000);
        }
        if s.shield_paused || prev.shield_paused || s.shield.is_none() {
            self.previous_sample = None;
        }
        if let Some(((at, before), now)) = self
            .previous_sample
            .zip(s.shield)
            .filter(|((at, _), _)| time > *at)
        {
            s.recovery = Some((now - before) * 1000. / time.saturating_sub(at) as f64);
        }
    }
    fn sample(&mut self, snap: &mut Snapshot, time: i64, incident: bool) -> bool {
        if incident {
            snap.incident = snap
                .history
                .iter()
                .filter(|point| {
                    point["time"]
                        .as_i64()
                        .is_some_and(|at| (time.saturating_sub(60000)..time).contains(&at))
                })
                .cloned()
                .collect();
            self.incident_until = Some(time.saturating_add(10000));
            snap.record("系统", "事故片段 · 保留此前约 60 秒及随后 10 秒");
        }
        if !incident
            && snap
                .history
                .last()
                .and_then(|p| p["time"].as_i64())
                .is_some_and(|last| (0..1000).contains(&time.saturating_sub(last)))
        {
            return false;
        }
        let s = &snap.state;
        let point = json!({
            "time": time, "speed": s.speed, "g": s.g, "radar": s.radar, "vertical": s.vertical,
            "landed": s.landed, "gear": s.gear, "altitude": s.altitude, "shield": s.shield,
            "hull": s.hull, "heart": s.heart, "faces": s.faces, "alarms": snap.alarms,
            "break": self.ship_break, "heartBreak": self.heart_break,
        });
        self.ship_break = false;
        self.heart_break = false;
        if self.incident_until.is_some_and(|until| time <= until) && snap.incident.len() < 72 {
            snap.incident.push(point.clone());
        }
        snap.history.push(point);
        if snap.history.len() > 61 {
            snap.history.remove(0);
        }
        self.previous_sample = s.shield.map(|value| (time, value));
        true
    }
}

fn actor_events(
    snap: &mut Snapshot,
    t: &mut Continuity,
    raw: &TelemetryStreamResponse,
    elapsed: Option<i64>,
) -> bool {
    if raw.actor.is_none()
        || snap.state.seated
        || snap.state.game != Some(3)
        || t.recovered_at
            .zip(snap.state.time)
            .is_some_and(|(at, now)| !(0..5000).contains(&now.saturating_sub(at)))
    {
        t.recovered_at = None;
    }
    if snap.state.game == Some(1) {
        t.injury = None;
    }
    let (mut changed, mut entered, mut injured) = (false, false, false);
    for e in raw.events.iter().flat_map(|e| &e.events) {
        let text = match e.r#type {
            1 => "角色出现",
            2 => "角色死亡",
            3 => "进入座位",
            4 => "离开座位",
            5 => "角色重生",
            6 => "角色倒地",
            _ => "未知事件",
        };
        snap.record("角色", text);
        changed |= matches!(e.r#type, 1..=5);
        if matches!(e.r#type, 1..=3 | 5 | 6) {
            t.recovered_at = None;
        }
        match e.r#type {
            1 | 5 => t.injury = None,
            2 | 6 => {
                injured = true;
                if !t.injury.as_ref().is_some_and(|i| i.dead) {
                    t.injury = Some(Injury {
                        dead: e.r#type == 2,
                        minimum: snap.state.health,
                        stable: None,
                    });
                }
            }
            3 | 4 => entered = e.r#type == 3,
            _ => (),
        }
    }
    // A recovery inferred from vitals only changes the display, never Feed::tap's life lock.
    let s = &snap.state;
    if let Some(i) = t.injury.as_mut().filter(|i| !i.dead && !injured) {
        if entered && s.seated && s.game == Some(3) {
            t.injury = None;
        } else {
            if let Some(h) = s.health {
                i.minimum = Some(i.minimum.map_or(h, |old| old.min(h)));
            }
            let healed = s
                .health
                .zip(i.minimum)
                .is_some_and(|(h, m)| h >= 25. && h - m >= 10.);
            let stable = s.game == Some(3)
                && s.menu == Some(false)
                && matches!(s.movement, Some(1 | 2))
                && s.intoxication != Some(3)
                && s.heart > Some(0.)
                && s.oxygen >= Some(50.)
                && (healed || s.health >= Some(90.) && s.oxygen >= Some(90.));
            i.stable = stable.then(|| i.stable.zip(elapsed).map_or(0, |(n, dt)| n + dt.min(500)));
            if i.stable >= Some(1000) {
                t.injury = None;
                t.recovered_at = s.time;
                snap.record("角色", "恢复行动能力（推断）");
            }
        }
    }
    snap.state.down = t.injury.is_some() && (injured || raw.actor.is_some());
    snap.state.aid = match &t.injury {
        Some(i) if snap.state.down => Some(if i.dead { "dead" } else { "downed" }),
        None if t.recovered_at.is_some() => Some("recovered"),
        _ => None,
    };
    changed
}

fn alerts(s: &mut State, prev: &State, same: bool) -> Vec<String> {
    let mut active = vec![];
    if s.missile == Some(true) {
        active.push("导弹来袭，请采取对抗措施".into());
    }
    if s.down {
        active.push("角色失去行动能力".into());
    }
    if same && s.airborne() {
        s.sink_warning = if prev.sink_warning {
            s.radar < Some(35.) && s.vertical < Some(-3.5)
        } else {
            s.fast() && prev.fast()
        };
    }
    if s.sink_warning {
        active.push("近地下降过快".into());
    }
    if same && !s.shield_paused && !prev.shield_paused && s.faces.len() == prev.faces.len() {
        for (face, prior) in s.faces.iter_mut().zip(&prev.faces) {
            face.low = face.value.is_some_and(|n| {
                if prior.low {
                    n < 25.
                } else {
                    n < 20. && prior.value.is_some_and(|p| p < 20.)
                }
            });
            if face.low {
                active.push(format!("{}盾过低", face.name));
            }
        }
    }
    for (condition, text) in [
        (s.hit == Some(true), "舰体受击"),
        (s.prox == Some(true), "接近警告"),
        (s.decoy.is_some_and(|n| n <= 5), "诱饵弹余量低"),
        (s.display["power"]["weapons"] == false, "武器系统未供电"),
        (s.oxygen.is_some_and(|n| n < 25.), "血氧过低"),
        (s.health.is_some_and(|n| n < 25.), "生命值过低"),
        (s.breathable == Some(false) && !s.seated, "大气不可呼吸"),
        (
            s.eta.is_some_and(|n| n > 0. && n <= 15.),
            "量子航行即将抵达",
        ),
    ] {
        if condition {
            active.push(text.into());
        }
    }
    active
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample(n: u64) -> TelemetryStreamResponse {
        let gauge = Gauge {
            current: 95.,
            max: 100.,
        };
        let place = LocationName {
            id: "site".into(),
            display_name: "合成地点".into(),
        };
        let switch = Availability {
            active: true,
            enabled: true,
        };
        TelemetryStreamResponse {
            header: Some(FrameHeader {
                sequence: n,
                game_time_unix_ms: n as i64 * 500,
            }),
            game: Some(GameFrame {
                state: 3,
                ..Default::default()
            }),
            actor: Some(ActorFrame {
                state: Some(ActorState {
                    crew_role: 1,
                    locomotion: 3,
                    uec_balance: 9_007_199_254_740_993 + n as i64,
                    tracked_contract: Some(ActorContract {
                        revision: 1,
                        details: (n == 1).then(|| ContractDetails {
                            title: "任务".into(),
                            ..Default::default()
                        }),
                    }),
                    location: Some(ActorLocation {
                        hierarchy: vec![place.clone()],
                        jurisdiction: Some(place),
                        ..Default::default()
                    }),
                    ..Default::default()
                }),
                vitals: Some(ActorVitals {
                    heart_rate: 70.,
                    health: Some(gauge),
                    oxygen: Some(gauge),
                    hunger: Some(gauge),
                    thirst: Some(gauge),
                    body_temperature: Some(gauge),
                    ..Default::default()
                }),
                environment: Some(ActorEnvironment::default()),
            }),
            vehicle: Some(VehicleFrame {
                state: Some(VehicleState {
                    class_name: "mock".into(),
                    health: Some(1.),
                    doors: Some(VehicleDoorState {
                        open_state: 1,
                        lock_state: 1,
                    }),
                    shields: Some(VehicleShields {
                        level: 0.5,
                        faces: vec![0.8, 0.1],
                    }),
                    power: Some(VehiclePowerState {
                        weapons: true,
                        ..Default::default()
                    }),
                    flight: Some(VehicleFlight {
                        state: Some(VehicleFlightState {
                            gear: Some(3),
                            ..Default::default()
                        }),
                        settings: Some(VehicleFlightSettings {
                            ifcs_cruise_mode: Some(switch),
                            ifcs_g_safe: Some(switch),
                            ifcs_speed_limiter: Some(switch),
                            ifcs_coupled: Some(switch),
                            ..Default::default()
                        }),
                        instruments: Some(VehicleFlightInstruments {
                            speed: 100.,
                            vertical_speed_indicator: -6.,
                            radar_altitude: 20.,
                            altitude: Some(f32::MAX),
                            quantum_fuel: Some(0.75),
                            g_meter: Some(gauge),
                            boost: Some(VehicleThrusterBoost::default()),
                            ..Default::default()
                        }),
                    }),
                    ..Default::default()
                }),
            }),
            weapons: Some(WeaponsFrame {
                countermeasures: vec![Countermeasures {
                    r#type: 1,
                    amount: 8,
                }],
                ..Default::default()
            }),
            ..Default::default()
        }
    }
    #[test]
    fn gap_is_not_a_new_scene_and_reconnect_is() {
        let mut session = Session::default();
        session.accept(&sample(1));
        let scene = session.snapshot.state.scene;
        session.accept(&sample(3));
        assert_eq!(session.snapshot.state.scene, scene);
        assert!(session
            .snapshot
            .notices
            .iter()
            .any(|n| !n.alarm && n.text.contains("序号跳变")));
        let mut respawn = sample(4);
        respawn.events = Some(EventsFrame {
            events: vec![GameEvent { r#type: 5 }],
        });
        session.accept(&respawn);
        assert_eq!(
            session.snapshot.state.contract.as_ref().unwrap().title,
            "任务"
        );
        let before = session.snapshot.state.scene;
        session.disconnect();
        session.accept(&sample(5));
        assert!(session.snapshot.state.scene > before);
        assert!(session.snapshot.state.contract.is_none());
        let mut renamed = sample(6);
        renamed
            .vehicle
            .as_mut()
            .unwrap()
            .state
            .as_mut()
            .unwrap()
            .name = "另一艘".into();
        session.accept(&renamed);
        assert!(!session.snapshot.state.faces[1].low);
    }

    #[test]
    fn drive_start_replaces_approach_before_alignment_but_not_on_standby() {
        let mut session = Session::default();
        for (n, (phase, mode, operator, expected)) in [
            (Some(2), Some(2), None, false), // SCM standby
            (Some(2), Some(1), None, true),  // NAV, no destination or progress yet
            (Some(2), None, None, true),     // no master mode on this vehicle
            (None, None, Some(8), true),     // explicit quantum navigation
            (Some(3), None, None, true),
            (Some(4), None, None, true),
            (Some(5), Some(1), Some(8), false),
            (Some(1), Some(1), Some(8), false),
            (Some(2), Some(3), None, false), // stealth standby
            (None, None, None, false),
        ]
        .into_iter()
        .enumerate()
        {
            let mut f = sample(n as u64 + 1);
            f.actor
                .as_mut()
                .unwrap()
                .state
                .as_mut()
                .unwrap()
                .operator_mode = operator;
            let v = f.vehicle.as_mut().unwrap().state.as_mut().unwrap();
            v.shields = None;
            v.master_mode = mode.map(|mode| VehicleMasterModeState {
                mode,
                spooled: false,
            });
            v.quantum_travel = phase.map(|state| VehicleQuantumTravel {
                state,
                eta_seconds: Some(20.),
                remaining_distance_m: Some(400.),
                ..Default::default()
            });
            session.accept(&f);
            let frame = session.snapshot.public_input();
            assert_eq!(
                frame["view"],
                if expected { "quantum" } else { "flight" },
                "step {n}"
            );
            assert_eq!(frame["state"]["approach"], !expected);
            assert_eq!(frame["state"]["eta"].is_number(), phase == Some(4));
            assert_eq!(frame["state"]["remaining"].is_number(), phase == Some(4));
        }
    }

    #[test]
    fn live_and_archive_omit_sample_estimates() {
        let mut session = Session::default();
        for i in 1..=3 {
            session.accept(&sample(i));
        }
        let packet = session.snapshot.public_input();
        assert!(packet.get("trip").is_none());
        assert!(packet["state"].get("recovery").is_none());
        let stats = session.snapshot.recording(1).stats;
        for key in [
            "distance", "online", "flight", "legs", "hydrogen", "quantum", "decoy", "noise",
        ] {
            assert!(stats.get(key).is_none(), "{key}");
        }
        assert_eq!(stats["maxSpeed"], 100.);
        assert_eq!(stats["uec"], "2");
    }

    #[test]
    fn shared_cockpit_trace_matches_session_fixture() {
        let mut session = Session::default();
        let trace: Vec<Value> = serde_json::from_str(include_str!("../../stations.json")).unwrap();
        for (index, row) in trace.into_iter().enumerate() {
            let mut f = sample(index as u64 + 1);
            let v = f.vehicle.as_mut().unwrap().state.as_mut().unwrap();
            v.flight.as_mut().unwrap().state.as_mut().unwrap().gear = Some(1);
            v.master_mode = Some(VehicleMasterModeState {
                mode: 2,
                spooled: true,
            });
            v.shields.as_mut().unwrap().faces[1] = row[1].as_f64().unwrap() as f32 / 100.;
            v.quantum_travel = Some(VehicleQuantumTravel {
                state: row[0].as_i64().unwrap() as i32,
                ..Default::default()
            });
            v.annunciators = Some(VehicleAnnunciator {
                misl: if row[2] == true { 5 } else { 1 },
                ..Default::default()
            });
            session.accept(&f);
            let frame = session.snapshot.public_input();
            assert_eq!(frame["view"], row[3]);
            assert_eq!(frame["alarms"], row[4]);
            let notices: Vec<_> = frame["notices"]
                .as_array()
                .expect("live notices")
                .iter()
                .map(|n| &n["text"])
                .collect();
            assert_eq!(json!(notices), row[5]);
        }
    }

    #[test]
    fn native_alarms_statistics_and_event_boundaries() {
        let mut session = Session::default();
        session.accept(&sample(1));
        assert!(session.snapshot.alarms.is_empty());
        let mut next = sample(2);
        next.weapons.as_mut().unwrap().countermeasures[0].amount = 5;
        session.accept(&next);
        let snap = &session.snapshot;
        assert_eq!(snap.alarms, ["近地下降过快", "后盾过低", "诱饵弹余量低"]);
        assert_eq!(snap.view, "combat");
        assert_eq!(snap.stats.uec.as_deref(), Some("1"));
        assert!(snap.state.altitude.is_none());
        assert_eq!(snap.state.contract.as_ref().unwrap().title, "任务");
        assert_eq!(snap.state.display["switches"]["coupled"], true);
        assert_eq!(snap.state.display["path"][0], "合成地点");
        assert!(!session.accept(&next));
        let mut landing = sample(3);
        let ship = landing.vehicle.as_mut().unwrap().state.as_mut().unwrap();
        ship.flight
            .as_mut()
            .unwrap()
            .state
            .as_mut()
            .unwrap()
            .is_landed = true;
        ship.health = Some(0.);
        ship.shields.as_mut().unwrap().faces[1] = 0.22;
        session.accept(&landing);
        assert!(session.snapshot.state.faces[1].low);
        assert!(session.snapshot.log.iter().any(|e| e["kind"] == "着陆"));
        assert_eq!(session.snapshot.incident.len(), 2);
        session.accept(&sample(6));
        assert!(session.snapshot.alarms.is_empty());
        assert_eq!(session.snapshot.history.last().unwrap()["break"], true);
        let mut menu = sample(7);
        menu.game.as_mut().unwrap().state = 1;
        session.accept(&menu);
        assert!(session.snapshot.state.heart.is_none());
        assert!(session.snapshot.state.key.is_none());
        assert_eq!(session.snapshot.view, "perf");
    }
    #[test]
    fn native_quantum_and_rescue_reset_on_fresh_evidence_only() {
        let mut session = Session::default();
        for n in 1..=2 {
            let mut f = sample(n);
            let v = f.vehicle.as_mut().unwrap().state.as_mut().unwrap();
            v.quantum_travel = Some(VehicleQuantumTravel {
                state: 4,
                eta_seconds: Some(10.),
                remaining_distance_m: Some(100.),
                ..Default::default()
            });
            if n == 2 {
                v.flight
                    .as_mut()
                    .unwrap()
                    .instruments
                    .as_mut()
                    .unwrap()
                    .quantum_fuel = Some(0.5);
            }
            session.accept(&f);
            assert_eq!(session.snapshot.view, "quantum");
            assert_eq!(session.snapshot.alarms, ["量子航行即将抵达"]);
        }
        assert_eq!(session.snapshot.state.quantum, Some(50.));
        session.accept(&sample(3));
        assert!(session.snapshot.state.shield_paused);
        for n in 4..=7 {
            let mut f = sample(n);
            f.actor.as_mut().unwrap().state.as_mut().unwrap().locomotion = 1;
            if n == 4 {
                f.events = Some(EventsFrame {
                    events: vec![GameEvent { r#type: 6 }],
                });
            }
            session.accept(&f);
            assert_eq!(session.snapshot.view, "life");
            assert_eq!(session.snapshot.state.down, n < 7);
            assert!(session.snapshot.state.key.is_none());
        }
        assert_eq!(session.snapshot.state.aid, Some("recovered"));
        session.accept(&sample(8));
        let mut foot = sample(9);
        foot.actor
            .as_mut()
            .unwrap()
            .state
            .as_mut()
            .unwrap()
            .locomotion = 1;
        session.accept(&foot);
        assert_eq!(session.snapshot.state.aid, None);
        assert_eq!(session.snapshot.log[0]["text"], "恢复行动能力（推断）");
        session.disconnect();
        for n in 1..=140 {
            session.accept(&sample(n));
            session.snapshot.record("测试", "合成");
        }
        assert_eq!(session.snapshot.history.len(), 61);
        assert_eq!(session.snapshot.log.len(), 100);
        assert!(session.snapshot.dropped >= 40);
        assert!(session
            .snapshot
            .log
            .windows(2)
            .all(|p| p[0]["id"].as_u64().unwrap() == p[1]["id"].as_u64().unwrap() + 1));
    }
}
