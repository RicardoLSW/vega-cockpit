const { test } = require("node:test");
const assert = require("node:assert/strict");
const { Session, normalize, arrange, allowed, clock } = require("./session_fixture.cjs");
const { FrameFixture } = require("./telemetry_fixture.cjs");
function fixture(scene = "normal") {
  const d = new FrameFixture();
  d.select(scene);
  return d.next();
}
test("legacy charts keep bounded live samples only and clear on disconnect", () => {
  const { Session: LiveSession } = require("./web/session.js");
  const live = new LiveSession();
  assert.equal(live.stats, undefined);
  for (let t = 0; t <= 62000; t += 100) {
    live.state = { time: t, key: "A", heart: 70, hull: 95, speed: 42 };
    live.sampleTrend();
  }
  assert.equal(live.history.length, 61);
  assert.equal(live.history.at(-1).time, 62000);
  assert.equal(live.history.at(-1).speed, undefined);
  live.state = { time: 63000, key: "B", heart: 71, hull: 0 };
  live.sampleTrend();
  assert.equal(live.history.at(-1).break, true);
  assert.equal(live.history.at(-1).hull, 0);
  live.disconnect();
  assert.deepEqual(live.history, []);
});
test("v1 distinguishes absent subframes, unknown enums, zero and invalid gauges", () => {
  const raw = fixture("partial");
  raw.actor.vitals.oxygen = { current: 10, max: 0 };
  raw.vehicle.state.flight.instruments.speed = 0;
  raw.vehicle.state.annunciators = { misl: 99 };
  const s = normalize(raw);
  assert.equal(s.speed, 0);
  for (const k of ["oxygen", "quantum", "noise", "missile", "altitude"]) assert.equal(s[k], null, k);
  assert.equal(s.decoy, 48);
  assert.equal(normalize({}).speed, null);
  assert.equal(normalize(fixture("away")).ship, null);
  assert.equal(normalize(fixture("menu")).heart, null);
  assert.equal(clock(3601), "01:00:01");
  assert.equal(clock(null), "—");
});
test("space altitude sentinels are gaps, independent of sea level, speed and touchdown", () => {
  const d = new FrameFixture(),
    m = new Session();
  const floatMax = 3.4028234663852886e38;
  for (const radar of [1_000_000, -1_000_000, floatMax, Infinity, NaN, null]) {
    const raw = d.next();
    Object.assign(raw.vehicle.state.flight.instruments, { radar_altitude: radar, altitude: -15, speed: 1e6 });
    m.accept(raw);
    assert.equal(m.state.radar, null);
    assert.equal(m.history.at(-1).radar, null);
    assert.equal(m.state.altitude, -15);
    assert.equal(m.state.speed, 1e6);
  }
  for (const radar of [999_999, 0]) {
    const raw = d.next();
    Object.assign(raw.vehicle.state.flight.instruments, { radar_altitude: radar, altitude: floatMax });
    m.accept(raw);
    assert.equal(m.state.radar, radar);
    assert.equal(m.state.altitude, null);
    assert.equal(m.state.landed, false);
  }
});
test("only supported face layouts, matching labels, loadout and power", () => {
  for (const [n, expected] of [
    [1, ["全向"]],
    [2, ["前", "后"]],
    [3, []],
    [4, ["前", "后", "左", "右"]],
  ]) {
    const raw = fixture();
    raw.vehicle.state.shields.faces = Array(n).fill(0.125);
    const s = normalize(raw);
    assert.deepEqual(
      s.faces.map((f) => f.name),
      expected,
    );
    assert.ok(s.faces.every((f) => f.value === 12.5));
    assert.equal(Object.keys(s.power).length, 9);
    assert.ok(s.weapons[0].ready_to_fire);
  }
});
test("events stay ordered; duplicate frames ignored; contract is revision scoped", () => {
  const m = new Session();
  const d = new FrameFixture();
  const raw = d.next();
  raw.events = { events: [{ type: 6 }, { type: 2 }, { type: 5 }] };
  m.accept(raw);
  m.accept(raw);
  assert.deepEqual(
    m.log
      .filter((e) => e.kind === "角色")
      .map((e) => e.text)
      .reverse(),
    ["角色倒地", "角色死亡", "角色重生"],
  );
  const title = m.state.contract.title;
  const r = d.next();
  delete r.actor.state.tracked_contract.details;
  m.accept(r);
  assert.equal(m.state.contract.title, title);
  r.header.sequence++;
  r.actor.state.tracked_contract.revision++;
  m.accept(r);
  assert.equal(m.state.contract, null);
  m.disconnect();
  m.accept({ ...raw, actor: r.actor });
  assert.equal(m.state.contract, null);
});
test("approach follows gear state but only an SDK touchdown ends a flight", () => {
  const d = new FrameFixture(),
    m = new Session();
  d.select("landing");
  m.accept(d.next());
  assert.equal(m.state.approach, true);
  assert.equal(m.state.gear, 2);
  for (let i = 0; i < 19; i++) m.accept(d.next());
  assert.equal(m.state.gear, 3);
  assert.equal(m.state.landed, false);
  assert.ok(m.state.radar > 0);
  m.accept(d.next());
  assert.equal(m.state.landed, true);
  assert.equal(m.state.radar, 0);
  const duration = m.stats.flight;
  m.accept(d.next());
  assert.equal(m.stats.flight, duration);
  assert.equal(m.log.filter((e) => e.kind === "着陆").length, 1);
  assert.equal(m.history.at(-1).vertical, 0);
  assert.equal(m.history.at(-1).landed, true);
  m.disconnect();
  assert.equal(m.state.approach, false);
});
test("low altitude descent alert is debounced, latched and cleared on missing sensors", () => {
  const m = new Session(),
    d = new FrameFixture();
  d.select("landing");
  function tick(radar, vertical, gear = 3) {
    const raw = d.next();
    const f = raw.vehicle.state.flight;
    f.state.gear = gear;
    Object.assign(f.instruments, { radar_altitude: radar, vertical_speed_indicator: vertical });
    m.accept(raw);
    return m.state.sinkWarning;
  }
  assert.equal(tick(30, -5), false);
  assert.equal(tick(27, -6), true);
  assert.ok(m.alarms.some((a) => a.includes("下降过快")));
  assert.equal(tick(32, -4), true);
  assert.equal(tick(33, -3), false);
  tick(24, -5);
  assert.equal(tick(21, -6), true);
  assert.equal(tick(null, -6), false);
  assert.equal(tick(0, null), false);
  assert.equal(m.state.landed, false);
  tick(20, -6);
  assert.equal(tick(19, -7, 0), false);
  assert.equal(m.state.approach, false);
  assert.equal(m.log.filter((e) => e.text.includes("下降过快")).length, 1);
});
test("combat takes display priority without suppressing sink detection", () => {
  const m = new Session(),
    d = new FrameFixture();
  d.select("sink");
  for (let i = 0; i < 2; i++) {
    const frame = d.next();
    frame.vehicle.state.annunciators.misl = 5;
    m.accept(frame);
  }
  assert.equal(m.view, "combat");
  assert.equal(m.state.approach, false);
  assert.ok(m.alarms[0].includes("导弹"));
  assert.ok(m.alarms.includes("近地下降过快"));
  for (let i = 0; i < 5; i++) m.accept(d.next());
  assert.deepEqual(m.alarms, ["接近警告"]);
  m.accept(d.next());
  assert.deepEqual(m.alarms, []);
});
test("guided tour switches stations once through touchdown, is cancellable and never actuates", () => {
  const m = new Session(),
    d = new FrameFixture(),
    views = [];
  const before = JSON.stringify(d.values);
  d.select("tour");
  for (let j = 0; j < 120; j++) {
    m.accept(d.next());
    if (views.at(-1) !== m.view) views.push(m.view);
  }
  assert.deepEqual(views, ["flight", "combat", "flight", "quantum", "flight", "life"]);
  assert.ok(m.log.some((e) => e.kind === "着陆"));
  assert.equal(d.scene, "away");
  assert.equal(d.touring, false);
  assert.equal(JSON.stringify(d.values), before);
  d.select("tour");
  d.next();
  assert.equal(d.touring, true);
  assert.equal(d.values.decoy, 48);
  d.select("normal");
  for (let j = 0; j < 12; j++) d.next();
  assert.equal(d.scene, "normal");
  assert.equal(d.touring, false);
});
test("approach yields to threats, quantum travel, leaving seat, and incapacitation", () => {
  for (const scene of ["alert", "travel", "align", "away", "turret", "down", "menu"]) {
    const d = new FrameFixture(),
      m = new Session();
    d.values.gear = true;
    d.select(scene);
    m.accept(d.next());
    assert.equal(m.state.approach, false, scene);
  }
});
test("situational priority, no automated action and no stale values on loss", () => {
  const m = new Session();
  const d = new FrameFixture();
  for (const [scene, view] of Object.entries({
    normal: "flight",
    align: "quantum",
    travel: "quantum",
    turret: "combat",
    away: "life",
    down: "life",
    menu: "perf",
    landing: "flight",
    alert: "combat",
  })) {
    d.select(scene);
    m.accept(d.next());
    assert.equal(m.view, view, scene);
  }
  for (let i = 0; i < 8; i++) m.accept(d.next());
  assert.equal(m.stats.missiles, 1);
  assert.equal(m.state.decoy, 48);
  assert.ok(m.alarms[0].includes("导弹"));
  m.disconnect();
  assert.equal(m.state.ship, null);
  assert.equal(m.state.speed, null);
  assert.equal(m.alarms.length, 0);
  assert.equal(m.view, "perf");
});
function injuryStream() {
  const m = new Session(),
    d = new FrameFixture();
  d.select("away");
  let seq = 0;
  function tick(
    health,
    types = [],
    { oxygen = 98, heart = 72, movement = 1, step = 1, menu = false, intoxication = 0 } = {},
  ) {
    const r = d.next();
    seq += step;
    r.header = { sequence: seq, game_time_unix_ms: 1800000000000 + seq * 50 };
    r.events.events = types.map((type) => ({ type }));
    r.game.menu_open = menu;
    r.actor.state.locomotion = movement;
    r.actor.vitals.health = health == null ? null : { current: health, max: 100 };
    r.actor.vitals.oxygen.current = oxygen;
    r.actor.vitals.heart_rate = heart;
    r.actor.vitals.intoxication_level = intoxication;
    m.accept(r);
  }
  return { m, tick };
}

test("field rescue without respawn clears only the live alert, preserving the incident", () => {
  for (const [before, after] of [
    [8, 55],
    [null, 100],
  ]) {
    const { m, tick } = injuryStream();
    tick(before, [6]);
    assert.ok(m.alarms.includes("角色失去行动能力"));
    for (let i = 0; i < 20; i++) tick(after);
    assert.equal(m.state.down, true);
    tick(after);
    assert.equal(m.state.down, false);
    assert.equal(m.view, "life");
    assert.deepEqual(m.alarms, []);
    assert.equal(allowed(m.state, [{ action_name: "v_lights" }], "v_lights"), false);
    assert.ok(m.incident[0].alarms.includes("角色失去行动能力"));
    tick(after);
    assert.equal(m.log.filter((e) => e.text.includes("恢复行动能力（推断）")).length, 1);
    assert.ok(!m.log.some((e) => e.text === "角色重生"));
    tick(7, [6]);
    assert.equal(m.state.down, true);
  }
});

test("down is not cleared by elapsed time, stale frames or interrupted recovery", () => {
  for (const bad of [
    { step: 3 },
    { menu: true },
    { heart: 0 },
    { oxygen: 10 },
    { movement: 0 },
    { movement: 3 },
    { intoxication: 3 },
  ]) {
    const { m, tick } = injuryStream();
    tick(8, [6]);
    for (let i = 0; i < 80; i++) tick(8);
    assert.equal(m.state.down, true);
    for (let i = 0; i < 15; i++) tick(95);
    tick(95, [], bad);
    for (let i = 0; i < 10; i++) tick(95);
    assert.equal(m.state.down, true);
    tick(null);
    for (let i = 0; i < 15; i++) tick(95);
    assert.equal(m.state.down, true);
    tick(95, [6]);
    assert.equal(m.state.down, true);
    tick(null, [5]);
    assert.equal(m.state.down, false);
  }
});

test("death cannot be cleared by normal readings or a seat event; explicit life events stay ordered", () => {
  const { m, tick } = injuryStream();
  tick(5, [6, 2]);
  for (let i = 0; i < 60; i++) tick(100);
  tick(100, [3], { movement: 3 });
  assert.equal(m.state.down, true);
  tick(100, [5, 6, 3], { movement: 3 });
  assert.equal(m.state.down, true);
  tick(100, [6, 1]);
  assert.equal(m.state.down, false);
  tick(5, [6]);
  m.disconnect();
  tick(100);
  assert.equal(m.state.down, false);
});

test("a new seat after rescue clears the downed alert without a respawn", () => {
  const m = new Session(),
    d = new FrameFixture();
  for (const c of ["down", "away", "normal"]) {
    d.select(c);
    m.accept(d.next());
  }
  assert.equal(m.state.down, false);
  assert.equal(m.view, "flight");
});
test("20 Hz ship changes break the next one-second history segment; walking does not interrupt pulse", () => {
  const m = new Session(),
    d = new FrameFixture();
  for (let j = 0; j <= 40; j++) {
    if (j === 1) d.select("dual");
    if (j === 21) d.select("away");
    const raw = d.next();
    raw.header.game_time_unix_ms = 1800000000000 + j * 50;
    m.accept(raw);
  }
  assert.equal(m.history.length, 3);
  assert.equal(m.history[1].break, true);
  assert.equal(m.history[2].heartBreak, false);
});
test("the final quantum draw belongs to this leg, not the next one", () => {
  const m = new Session(),
    d = new FrameFixture();
  d.select("align");
  m.accept(d.next());
  d.select("travel");
  for (let j = 0; j < 35; j++) m.accept(d.next());
  assert.equal(m.state.phase, 5);
  assert.equal(m.trip.toFixed(1), "7.0");
  d.select("normal");
  m.accept(d.next());
  assert.equal(m.trip, null);
});
test("incapacitation preserves pre-incident flight and ten seconds after, separate from the rolling tail", () => {
  const m = new Session(),
    d = new FrameFixture();
  for (let j = 0; j < 65; j++) m.accept(d.next());
  d.select("down");
  m.accept(d.next());
  const incident = m.state.time;
  d.select("revive");
  m.accept(d.next());
  d.select("normal");
  for (let j = 0; j < 90; j++) m.accept(d.next());
  assert.equal(m.incident[0].time, incident - 60000);
  assert.equal(m.incident.at(-1).time, incident + 10000);
  assert.ok(m.history[0].time > incident);
  assert.equal(m.stats.legs.length, 2);
  assert.equal(m.stats.legs[1].seconds, 64);
  assert.equal(m.stats.legs[0].seconds, 89);
});
test("hydrogen tracks the measured level and consumption without projecting range", () => {
  const m = new Session(),
    d = new FrameFixture();
  for (let i = 0; i <= 30; i++) {
    const frame = d.next();
    frame.vehicle.state.flight.instruments.hydrogen_fuel = (90 - i) / 100;
    m.accept(frame);
  }
  assert.equal(m.state.hydrogen, 60);
  assert.equal(m.stats.hydrogen, 30);
  assert.equal(Object.hasOwn(m.state, "endurance"), false);
  const refuel = d.next();
  refuel.vehicle.state.flight.instruments.hydrogen_fuel = 1;
  m.accept(refuel);
  assert.equal(m.state.hydrogen, 100);
  assert.equal(m.stats.hydrogen, 30);
  m.disconnect();
  m.accept(d.next());
  assert.equal(m.stats.hydrogen, 30);
});
function shieldStream() {
  const m = new Session();
  let sequence = 0,
    time = 1800000000000;
  function tick(faces, options = {}) {
    const { phase = 4, ms = 50, step = 1, hit, missile, ship = "ship", mode = 2, operator } = options;
    const raw = fixture();
    raw.header = { sequence: (sequence += step), game_time_unix_ms: (time += ms) };
    raw.actor.state.operator_mode = operator;
    const v = raw.vehicle.state;
    v.class_name = ship;
    v.master_mode = { mode };
    v.quantum_travel = phase == null ? null : { state: phase, eta_seconds: 120 };
    v.shields = faces == null ? null : { faces, level: faces[0] };
    v.annunciators = { hit: hit ? 5 : 1, misl: missile ? 5 : 1 };
    m.accept(raw);
  }
  return { m, tick };
}

test("shared cockpit trace: alert order, quantum pause, re-arm and cooldown", () => {
  const { m, tick } = shieldStream();
  for (const [phase, rear, missile, view, alarms, notices] of require("./stations.json")) {
    const count = m.log.length;
    tick([1, rear / 100], { phase, missile, ms: 500 });
    assert.equal(m.view, view);
    assert.deepEqual(m.alarms, alarms);
    assert.deepEqual(m.log.slice(0, m.log.length - count).reverse().map((e) => e.text), notices);
  }
});

test("20 Hz quantum switch: a short all-face dip never enters combat, history, log or cooldown", () => {
  const { m, tick } = shieldStream();
  for (let i = 0; i < 17; i++) tick([1, 1, 1, 1]);
  for (let i = 0; i < 12; i++) {
    tick([0, 0, 0, 0]);
    assert.equal(m.view, "quantum");
    assert.deepEqual(m.alarms, []);
    assert.ok(m.state.faces.every((f) => f.value === 0 && !f.low));
  }
  // The four readings need not recover on the same tick.
  tick([1, 0, 0, 0]);
  tick([1, 1, 1, 1]);
  assert.equal(m.history.at(-1).shield, 0);
  assert.deepEqual(m.history.at(-1).alarms, []);
  assert.equal(m.log.length, 0);
  tick([1, 0, 1, 1]);
  tick([1, 0, 1, 1]);
  assert.deepEqual(m.alarms, []);
  assert.equal(m.cooldown.size, 0);
});

test("NAV, quantum navigation, alignment and travel never qualify shield alarms or recovery rates", () => {
  for (const state of [
    { phase: 2, mode: 1 },
    { phase: 5, mode: 1 },
    { phase: null, operator: 8 },
    { phase: 3 },
    { phase: 4 },
  ]) {
    for (const n of [1, 2, 4]) {
      const { m, tick } = shieldStream();
      tick(Array(n).fill(1), { phase: 2 });
      for (let i = 0; i < 240; i++) {
        const faces = Array(n).fill(i < 120 ? 0 : 1);
        faces[0] = 0;
        tick(faces, state);
        assert.equal(m.view, [3, 4].includes(state.phase) ? "quantum" : "flight");
        assert.deepEqual(m.alarms, []);
        assert.ok(m.state.faces.every((face) => face.low === false));
        assert.equal(m.state.recovery, null);
      }
      assert.equal(m.state.shield, 0);
      assert.ok(m.history.every((p) => !p.alarms.length));
      assert.deepEqual(m.log, []);
      assert.equal(m.cooldown.size, 0);
    }
  }
});

test("entering quantum clears an existing low face but not independent hits or missiles", () => {
  const { m, tick } = shieldStream();
  tick([0, 1], { phase: 2 });
  tick([0, 1], { phase: 2 });
  assert.deepEqual(m.alarms, ["前盾过低"]);
  tick([0, 0], { phase: 3 });
  assert.equal(m.view, "quantum");
  assert.deepEqual(m.alarms, []);
  tick([0, 0], { missile: true });
  assert.deepEqual(m.alarms, ["导弹来袭，请采取对抗措施"]);
  assert.equal(m.view, "combat");
  assert.equal(m.stats.missiles, 1);
  tick([0, 0], { hit: true });
  assert.deepEqual(m.alarms, ["舰体受击"]);
  assert.equal(m.view, "quantum");
  assert.equal(m.log.filter((e) => e.text.includes("盾过低")).length, 1);
});

test("exit needs two fresh low readings, with ordinary hysteresis and a new rate baseline", () => {
  for (const phase of [1, 2, 5]) {
    const { m, tick } = shieldStream();
    tick([1], { phase: 2 });
    tick([0]);
    tick([0], { phase });
    assert.equal(m.view, "flight");
    assert.equal(m.state.recovery, null);
    tick([0], { phase });
    assert.deepEqual(m.alarms, ["全向盾过低"]);
    assert.equal(m.view, "combat");
    tick([0.24], { phase, ms: 1000 });
    assert.deepEqual(m.alarms, ["全向盾过低"]);
    tick([0.25], { phase, ms: 1000 });
    assert.deepEqual(m.alarms, []);
    assert.equal(m.state.recovery, 1);
  }
});

test("shield confirmation cannot bridge missing data, clock stalls, lost frames or ship changes", () => {
  for (const interrupt of ["gap", "missing", "layout", "ship", "time", "disconnect"]) {
    const { m, tick } = shieldStream();
    const low = [0, 0, 0, 0];
    const normal = { phase: 2 };
    tick(low, normal);
    if (interrupt === "disconnect") m.disconnect();
    if (interrupt === "missing") tick(null, normal);
    if (interrupt === "layout") tick([0, 0], normal);
    if (interrupt === "ship") tick(low, { ...normal, ship: "other" });
    tick(low, { ...normal, step: interrupt === "gap" ? 2 : 1, ms: interrupt === "time" ? 0 : 50 });
    assert.deepEqual(
      m.log.map((e) => e.kind),
      interrupt === "gap" ? ["系统"] : [],
      interrupt,
    );
    assert.equal(m.view, "flight", interrupt);
    tick(low, normal);
    assert.equal(m.alarms.length, 4, interrupt);
  }
});

test("a brief loss of quantum state and a long inter-frame pause cannot confirm low shields", () => {
  const { m, tick } = shieldStream();
  tick([1, 1, 1, 1]);
  tick([1, 1, 1, 1], { phase: null });
  tick([0, 0, 0, 0], { phase: null });
  tick([0, 0, 0, 0], { phase: null, ms: 1400 });
  tick([1, 1, 1, 1]);
  assert.deepEqual(m.log, []);
});

test("unknown phase holds a short dropout only on the same continuous ship", () => {
  for (const phase of [0, null]) {
    const { m, tick } = shieldStream();
    tick([0, 1]);
    for (let i = 0; i < 20; i++) tick([0, 1], { phase });
    assert.deepEqual(m.alarms, []);
    tick([0, 1], { phase });
    assert.deepEqual(m.alarms, []);
    tick([0, 1], { phase });
    assert.deepEqual(m.alarms, ["前盾过低"]);
    tick([0, 1]);
    tick([1, 0], { phase, ship: "new" });
    tick([1, 0], { phase, ship: "new" });
    assert.deepEqual(m.alarms, ["后盾过低"]);
  }
});

test("shield alarm debounce, hysteresis, cooldown and missing readings", () => {
  const m = new Session();
  const d = new FrameFixture();
  function tick(level) {
    const raw = d.next();
    raw.vehicle.state.shields.faces[1] = level;
    m.accept(raw);
  }
  tick(0.12);
  assert.equal(m.view, "flight");
  tick(0.13);
  assert.equal(m.view, "combat");
  tick(0.21);
  assert.equal(m.view, "combat");
  tick(0.26);
  assert.equal(m.view, "flight");
  tick(0.12);
  tick(0.1);
  assert.equal(m.view, "combat");
  assert.equal(m.log.filter((e) => e.text.includes("后盾")).length, 1);
  tick(null);
  assert.equal(m.view, "flight");
});
test("one-second integration and bounded replay never bridge lost time or vessel changes", () => {
  const m = new Session();
  const d = new FrameFixture();
  for (let i = 0; i < 80; i++) m.accept(d.next());
  assert.equal(m.history.length, 61);
  assert.equal(m.stats.flight, 79);
  const distance = m.stats.distance;
  assert.ok(distance > 0);
  assert.ok(m.stats.hydrogen > 0);
  m.disconnect();
  m.accept(d.next());
  assert.equal(m.stats.distance, distance);
  d.select("dual");
  m.accept(d.next());
  assert.equal(m.stats.distance, distance);
  assert.equal(m.state.recovery, null);
  const r = d.next();
  r.header.game_time_unix_ms += 20000;
  m.accept(r);
  assert.equal(m.stats.distance, distance);
  for (let i = 0; i < 120; i++) m.record("测试", "记录");
  assert.equal(m.log.length, 100);
  assert.ok(m.dropped >= 20);
});
test("actions require current pilot and list membership; vessel order intersects the current list", () => {
  const d = new FrameFixture();
  const raw = d.next();
  const list = [
    { action_name: "v_lights", holdable: false },
    { action_name: "v_invoke_ping", holdable: true },
  ];
  const s = normalize(raw);
  assert.equal(allowed(s, list, "bogus"), false);
  assert.equal(allowed(s, list, "v_lights", 500), false);
  assert.equal(allowed(s, list, "v_invoke_ping", 500), true);
  assert.equal(allowed(s, list, "v_invoke_ping", 10001), false);
  assert.equal(allowed(normalize(fixture("away")), list, "v_lights"), false);
  assert.equal(allowed(normalize(fixture("down")), list, "v_lights"), false);
  assert.deepEqual(arrange(["a", "b", "c"], ["c", "c", "gone"]), ["c", "a", "b"]);
  assert.equal(allowed(s, [], "v_lights"), false);
  assert.equal(allowed(normalize({}), list, "v_lights"), false);
});
