"use strict";
// SDK sc-5.0.4 · snake_case is the serde representation of the generated v1 messages.
const Vega = (() => {
  const num = (x) => (Number.isFinite(x) ? x : null);
  // sc-5.0.4 fields.toml: alt and radar_alt use the same space sentinel, including FLT_MAX.
  const altitudeMeters = (x) => (Number.isFinite(x) && Math.abs(x) < 1_000_000 ? x : null);
  const pct = (x) => (num(x) !== null && x >= 0 && x <= 1 ? x * 100 : null);
  const gauge = (g) => (g?.max > 0 && num(g.current) !== null ? pct(g.current / g.max) : null);
  const warning = (x) => (x === 1 ? false : [3, 4, 5, 6].includes(x) ? true : null);
  const binary = (x, yes, no) => (x === yes ? true : x === no ? false : null);
  const place = (p) => p?.display_name || p?.id || null;
  const faceNames = { 1: ["全向"], 2: ["前", "后"], 4: ["前", "后", "左", "右"] };
  const quantumDropoutMs = 1000;
  const weak = (face) => face?.value != null && face.value < 20;
  const events = ["未知事件", "角色出现", "角色死亡", "进入座位", "离开座位", "角色重生", "角色倒地"];
  const clock = (t) =>
    num(t) === null
      ? "—"
      : [Math.floor(t / 3600), Math.floor(t / 60) % 60, Math.floor(t) % 60]
          .map((n) => String(n).padStart(2, "0"))
          .join(":");
  function normalize(raw) {
    const game = raw.game,
      actor = [1, 2].includes(game?.state) ? null : raw.actor,
      a = actor?.state;
    const seated = a?.locomotion === 3,
      v = seated ? raw.vehicle?.state : null;
    const f = v?.flight,
      i = f?.instruments,
      x = f?.settings,
      ann = v?.annunciators,
      q = v?.quantum_travel;
    const w = seated ? raw.weapons : null,
      vit = actor?.vitals,
      loc = a?.location,
      env = actor?.environment;
    const faces = v?.shields?.faces || [];
    const stock = (type) => {
      const pods = w?.countermeasures?.filter((p) => p.type === type);
      return pods?.length ? num(pods.reduce((n, p) => n + p.amount, 0)) : null;
    };
    return {
      time: num(raw.header?.game_time_unix_ms),
      game: game?.state,
      debug: game?.debug,
      menu: game?.menu_open,
      mode: [null, "NAV", "SCM", "隐身"][v?.master_mode?.mode],
      ship: v?.name || v?.class_name || null,
      key: v?.class_name || v?.name || null,
      seated,
      seat: a?.seat_name,
      role: a?.crew_role,
      movement: a?.locomotion,
      turret: seated && (!!raw.turret || a?.crew_role === 2),
      turretNight: seated ? raw.turret?.light_amplification : null,
      pilot: !!v && a?.crew_role === 1,
      approach: false,
      sinkWarning: false,
      landed: f?.state?.is_landed,
      gear: f?.state?.gear,
      speed: num(i?.speed),
      heading: num(i?.heading),
      altitude: altitudeMeters(i?.altitude),
      radar: altitudeMeters(i?.radar_altitude),
      vertical: num(i?.vertical_speed_indicator),
      density: num(i?.atmospheric_density),
      g: num(i?.g_meter?.current),
      hydrogen: pct(i?.hydrogen_fuel),
      quantum: pct(i?.quantum_fuel),
      boost: pct(i?.boost?.reserves),
      hull: pct(v?.health),
      shield: pct(v?.shields?.level),
      faces: (faceNames[faces.length] || []).map((name, j) => ({ name, value: pct(faces[j]), low: false })),
      // NAV and the seat's quantum navigation mode may precede a target or outlast arrival.
      shieldPaused:
        v?.master_mode?.mode === 1 || (seated && a.operator_mode === 8) || [3, 4].includes(q?.state),
      power: v?.power || {},
      indicators: ann || {},
      missile: warning(ann?.misl),
      hit: warning(ann?.hit),
      prox: warning(ann?.prox),
      decoy: stock(1),
      noise: stock(2),
      weapons: w?.weapons || [],
      preset: w?.preset_name || (w?.preset_index != null ? `#${w.preset_index + 1}` : null),
      switches: {
        gear: binary(f?.state?.gear, 3, 1),
        doors: binary(v?.doors?.open_state, 1, 2),
        lock: binary(v?.doors?.lock_state, 2, 1),
        lights: v?.lights_enabled,
        cruise: x?.ifcs_cruise_mode?.active,
        coupled: x?.ifcs_coupled?.active,
        night: x?.flight_light_amplification,
        gsafe: x?.ifcs_g_safe?.active,
        limit: x?.ifcs_speed_limiter?.active,
      },
      disabled: {
        coupled: x?.ifcs_coupled?.enabled === false,
        gsafe: x?.ifcs_g_safe?.enabled === false,
        limit: x?.ifcs_speed_limiter?.enabled === false,
      },
      phase: q?.state,
      spool: pct(q?.spool_ratio),
      calibration: pct(q?.calibration_ratio),
      destination: place(q?.destination),
      eta: q?.state === 4 ? num(q.eta_seconds) : null,
      remaining: q?.state === 4 ? num(q.remaining_distance_m) : null,
      path: loc?.hierarchy?.map(place).filter(Boolean) || [],
      jurisdiction: place(loc?.jurisdiction),
      safe: loc?.armistice_zone,
      contract: a?.tracked_contract?.details || null,
      revision: a?.tracked_contract?.revision,
      crime: num(a?.crime_stat),
      uec: a?.uec_balance?.toString(),
      player: a?.player_name,
      heart: num(vit?.heart_rate),
      health: gauge(vit?.health),
      oxygen: gauge(vit?.oxygen),
      food: gauge(vit?.hunger),
      water: gauge(vit?.thirst),
      temperature: num(vit?.body_temperature?.current),
      intoxication: num(vit?.intoxication_level),
      pressure: num(vit?.pressure),
      gravity: num(vit?.gravity),
      external: num(env?.external_temperature),
      radiation: num(env?.ambient_radiation_rate),
      breathable: env?.breathable_atmosphere,
      feedback: actor ? raw.force_feedback : null,
      recovery: null,
      down: false,
    };
  }
  function arrange(names, saved) {
    const live = new Set(names);
    return [...new Set([...(Array.isArray(saved) ? saved : []), ...live])].filter((n) => live.has(n));
  }
  function allowed(s, list, name, hold = 0) {
    const item = list.find((a) => a.action_name === name);
    return (
      !!item &&
      s.game === 3 &&
      s.menu === false &&
      s.pilot &&
      !s.turret &&
      !s.down &&
      !!s.key &&
      Number.isInteger(hold) &&
      hold >= 0 &&
      hold <= 10000 &&
      (!hold || item.holdable === true)
    );
  }
  const delta = (a, b) => (a == null || b == null ? null : Math.max(0, a - b));
  const add = (a, b) => (b == null ? a : (a ?? 0) + b);
  class Session {
    constructor() {
      this.history = [];
      this.log = [];
      this.dropped = 0;
      this.stats = {
        online: 0,
        flight: 0,
        distance: null,
        maxSpeed: null,
        peak: null,
        hydrogen: null,
        quantum: null,
        missiles: 0,
        decoy: null,
        noise: null,
        uec: null,
        legs: [],
      };
      this.disconnect();
    }
    record(kind, text) {
      this.log.unshift({
        id: this.dropped + this.log.length + 1,
        time: this.state.time ?? Date.now(),
        kind,
        text,
      });
      if (this.log.length > 100) {
        this.log.pop();
        this.dropped++;
      }
    }
    disconnect() {
      this.state = normalize({});
      this.injury = null;
      this.alarms = [];
      this.view = "perf";
      this.sequence = null;
      this.incidentUntil = -Infinity;
      this.cooldown = new Map();
      this.lastQuantum = -Infinity;
      this.trip = null;
      this.previousSample = null;
    }
    actorEvents(raw, elapsedMs) {
      const s = this.state;
      // The front end has no active character. A missing actor during play is only a gap.
      if (s.game === 1) this.injury = null;
      let seatChanged = false,
        entered = false,
        injuredNow = false;
      for (const e of raw.events?.events || []) {
        this.record("角色", events[e.type] || "未知事件");
        if (e.type === 1 || e.type === 5) this.injury = null;
        if (e.type === 2 || e.type === 6) {
          injuredNow = true;
          if (!this.injury?.dead) this.injury = { dead: e.type === 2, minimum: s.health, stable: null };
        }
        if (e.type === 3 || e.type === 4) entered = e.type === 3;
        if ([1, 2, 3, 4, 5].includes(e.type)) seatChanged = true;
      }
      if (this.injury && !this.injury.dead && !injuredNow) {
        if (entered && s.seated && s.game === 3) this.injury = null;
        else this.checkRescue(elapsedMs);
      }
      // An absent actor is not evidence of either recovery or a second incident.
      s.down = !!this.injury && (!!raw.actor || injuredNow);
      return seatChanged;
    }
    checkRescue(elapsedMs) {
      // SDK 5.0.4 has no field-revive event. ON_FOOT also occurs while downed.
      // This estimate affects presentation only, never the native action lock.
      const s = this.state,
        injury = this.injury;
      if (s.health != null) injury.minimum = Math.min(injury.minimum ?? s.health, s.health);
      const healed = s.health != null && s.health >= 25 && s.health - injury.minimum >= 10;
      const stable =
        s.game === 3 &&
        s.menu === false &&
        [1, 2].includes(s.movement) &&
        s.intoxication !== 3 &&
        s.heart > 0 &&
        s.oxygen >= 50 &&
        (healed || (s.health >= 90 && s.oxygen >= 90));
      if (!stable) {
        injury.stable = null;
        return;
      }
      // Require at least three fresh observations over one second. A batch, gap or
      // long frame cannot manufacture a recovery from a single normal reading.
      injury.stable = !elapsedMs || injury.stable == null ? 0 : injury.stable + Math.min(elapsedMs, 500);
      if (injury.stable >= 1000) {
        this.injury = null;
        this.record("角色", "恢复行动能力（推断）");
      }
    }
    accept(raw) {
      if (!raw?.header || raw.header.sequence == null || !Number.isFinite(raw.header.game_time_unix_ms))
        return false;
      const seq = BigInt(raw.header.sequence);
      if (this.sequence != null && seq <= this.sequence) return false;
      const gap = this.sequence != null && seq !== this.sequence + 1n;
      this.sequence = seq;
      const prev = this.state,
        s = normalize(raw);
      this.state = s;
      if (gap) this.record("系统", "采样序号跳变 · 期间可能缺少事件");
      if (s.revision != null && s.revision === prev.revision && !s.contract) s.contract = prev.contract;
      const dt = (s.time - prev.time) / 1000;
      const continuous = !gap && prev.time != null && dt > 0 && dt <= 2;
      const wasInjured = this.injury != null;
      const seatChanged = this.actorEvents(raw, continuous ? s.time - prev.time : 0);
      const same =
        !!s.key &&
        continuous &&
        !seatChanged &&
        prev.key === s.key &&
        s.seat === prev.seat &&
        s.role === prev.role;
      const stat = this.stats;
      if (continuous) {
        stat.online += dt;
        if (s.uec != null && prev.uec != null && !seatChanged)
          stat.uec = String(BigInt(stat.uec ?? 0) + BigInt(s.uec) - BigInt(prev.uec));
      }
      if (!same) {
        this.lastQuantum = -Infinity;
        this.trip = null;
        this.previousSample = null;
      }
      if (s.pilot && s.landed === false) {
        for (const [key, value] of [
          ["maxSpeed", s.speed],
          ["peak", s.g],
        ])
          if (value != null) stat[key] = Math.max(stat[key] ?? value, value);
        if (same && prev.pilot && prev.landed === false && stat.legs.length) {
          stat.legs[0].seconds += dt;
          stat.flight += dt;
          if (s.speed != null && prev.speed != null)
            stat.distance = add(stat.distance, ((prev.speed + s.speed) * dt) / 2);
        } else {
          stat.legs.unshift({ time: s.time, seconds: 0 });
          if (stat.legs.length > 20) stat.legs.pop();
        }
      }
      if (same) {
        for (const k of ["decoy", "noise", "hydrogen", "quantum"]) {
          const used = delta(prev[k], s[k]);
          stat[k] = add(stat[k], used);
          if (used > 0 && ["decoy", "noise"].includes(k))
            this.record("防御", `${k === "decoy" ? "诱饵弹" : "噪声场"} 减少 ${used} · 余 ${s[k]}`);
        }
        if (s.hull != null && prev.hull != null && prev.hull > s.hull)
          this.record("防御", `舰体下降 ${(prev.hull - s.hull).toFixed(1)} 个百分点`);
      }
      if ([3, 4].includes(s.phase)) {
        if (![3, 4].includes(prev.phase) || s.destination !== prev.destination) this.trip = null;
        this.trip = add(
          this.trip,
          same && [3, 4].includes(prev.phase) && prev.destination === s.destination
            ? delta(prev.quantum, s.quantum)
            : null,
        );
      } else if (same && s.phase === 5 && prev.phase === 4) {
        this.trip = add(this.trip, delta(prev.quantum, s.quantum));
      } else if (s.phase !== 5) this.trip = null;
      if (s.quantum == null) this.trip = null;
      // Bridge only missing drive state, never an explicit exit or a new seat/ship.
      if (s.shieldPaused) this.lastQuantum = s.time;
      else if ([1, 2, 5].includes(s.phase)) this.lastQuantum = -Infinity;
      else s.shieldPaused = s.time - this.lastQuantum <= quantumDropoutMs;
      if (s.shieldPaused || prev.shieldPaused) this.previousSample = null;
      if (
        this.previousSample &&
        s.shield != null &&
        this.previousSample.shield != null &&
        s.time > this.previousSample.time
      )
        s.recovery = ((s.shield - this.previousSample.shield) * 1000) / (s.time - this.previousSample.time);
      // Extrapolate only from 30–60 s of continuous airborne fuel use, never across a refuel.
      s.endurance = null;
      if (
        !same ||
        !s.pilot ||
        s.landed !== false ||
        s.hydrogen == null ||
        prev.hydrogen == null ||
        s.hydrogen > prev.hydrogen
      )
        this.burn = [];
      if (s.pilot && s.landed === false && s.hydrogen != null) {
        const lastBurn = this.burn.at(-1);
        if (!lastBurn || s.time - lastBurn.time >= 1000) this.burn.push({ time: s.time, level: s.hydrogen });
        while (s.time - this.burn[0].time > 60000) this.burn.shift();
        const elapsed = (s.time - this.burn[0].time) / 1000,
          used = this.burn[0].level - s.hydrogen;
        if (elapsed >= 30 && used >= 0.1) s.endurance = (s.hydrogen * elapsed) / used;
      }
      this.alerts(prev, same);
      const defend = s.missile || s.faces.some((face) => face.low);
      if (defend) s.approach = false;
      this.view =
        s.game === 1 || s.game === 2 || !raw.actor
          ? "perf"
          : s.down
            ? "life"
            : s.turret || defend
              ? "combat"
              : !s.seated
                ? "life"
                : [3, 4].includes(s.phase)
                  ? "quantum"
                  : "flight";
      // Preserve discontinuities even when a change occurs between 1 Hz samples.
      this.shipBreak ||= !same;
      this.heartBreak ||= !continuous || s.heart == null || prev.heart == null;
      const last = this.history.at(-1);
      const incident = (s.down && !wasInjured) || (same && s.hull === 0 && prev.hull > 0);
      if (incident) {
        this.incident = this.history.filter((p) => p.time >= s.time - 60000 && p.time < s.time);
        this.incidentUntil = s.time + 10000;
        this.record("系统", "事故片段 · 保留此前约 60 秒及随后 10 秒");
      }
      if (incident || !last || s.time - last.time >= 1000 || s.time < last.time) {
        const { time, speed, g, radar, altitude, shield, hull, heart, faces } = s;
        const point = {
          time,
          speed,
          g,
          radar,
          vertical: s.vertical,
          landed: s.landed,
          gear: s.gear,
          altitude,
          shield,
          hull,
          heart,
          faces,
          alarms: this.alarms,
          break: this.shipBreak,
          heartBreak: this.heartBreak,
        };
        this.shipBreak = this.heartBreak = false;
        if (s.time <= this.incidentUntil && this.incident.length < 72) this.incident.push(point);
        this.history.push(point);
        this.previousSample = point;
        if (this.history.length > 61) this.history.shift();
      }
      return true;
    }
    shieldAlerts(prev, same, active) {
      const s = this.state;
      // Both readings must be outside quantum, including the first pair after exit.
      if (!same || s.shieldPaused || prev.shieldPaused || prev.faces.length !== s.faces.length) return;
      for (const [j, face] of s.faces.entries()) {
        const prior = prev.faces[j];
        face.low = prior.low ? face.value != null && face.value < 25 : weak(prior) && weak(face);
        if (face.low) active.push(`${face.name}盾过低`);
      }
    }
    alerts(prev, same) {
      const s = this.state,
        active = [];
      if (s.missile) {
        active.push("导弹来袭，请采取对抗措施");
        if (!prev.missile || !same) this.stats.missiles++;
      }
      if (s.down) active.push("角色失去行动能力");
      // Application thresholds, not SDK hazard flags. A zero radar reading is not a touchdown.
      // Combat can hide the landing display; the warning still uses both physical samples.
      const landingConfig = (p) =>
        p.game === 3 &&
        p.menu === false &&
        p.pilot &&
        !p.turret &&
        !p.down &&
        [2, 3].includes(p.gear) &&
        ![3, 4].includes(p.phase);
      s.approach = landingConfig(s);
      const airborne = (p) =>
        landingConfig(p) && p.landed === false && p.radar != null && p.radar >= 0 && p.vertical != null;
      const fast = (p) => airborne(p) && p.radar <= 30 && p.vertical <= -5;
      if (same && airborne(s)) {
        s.sinkWarning = prev.sinkWarning ? s.radar < 35 && s.vertical < -3.5 : fast(prev) && fast(s);
      }
      if (s.sinkWarning) active.push("近地下降过快");
      if (same && s.pilot && prev.landed === false && s.landed === true) this.record("着陆", "已接地");
      this.shieldAlerts(prev, same, active);
      if (s.hit) active.push("舰体受击");
      if (s.prox) active.push("接近警告");
      if (s.decoy != null && s.decoy <= 5) active.push("诱饵弹余量低");
      if (s.power.weapons === false) active.push("武器系统未供电");
      if (s.oxygen != null && s.oxygen < 25) active.push("血氧过低");
      if (s.health != null && s.health < 25) active.push("生命值过低");
      if (s.breathable === false && !s.seated) active.push("大气不可呼吸");
      if (s.eta != null && s.eta > 0 && s.eta <= 15) active.push("量子航行即将抵达");
      for (const text of active) {
        if (this.alarms.includes(text) || (this.cooldown.get(text) ?? -Infinity) > s.time) continue;
        this.record("告警", text);
        this.cooldown.set(text, s.time + 8000);
      }
      this.alarms = active;
    }
  }
  return { Session, normalize, altitudeMeters, arrange, allowed, clock };
})();
if (typeof module !== "undefined") module.exports = Vega;
