const { test } = require("node:test");
const assert = require("node:assert/strict");
const { Session, normalize, arrange, allowed, clock } = require("./web/session.js");
const { Demo } = require("./web/demo.js");
function fixture(scene = "normal") {
  const d = new Demo();
  d.select(scene);
  return d.next();
}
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
  const d = new Demo();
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
  const d = new Demo(),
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
    d = new Demo();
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
    d = new Demo();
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
    d = new Demo(),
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
  assert.equal(d.trigger("demo_decoy", 0, 1000), 7);
  assert.equal(d.values.decoy, 48);
  d.select("normal");
  for (let j = 0; j < 12; j++) d.next();
  assert.equal(d.scene, "normal");
  assert.equal(d.touring, false);
});
test("approach yields to threats, quantum travel, leaving seat, and incapacitation", () => {
  for (const scene of ["alert", "travel", "align", "away", "turret", "down", "menu"]) {
    const d = new Demo(),
      m = new Session();
    d.values.gear = true;
    d.select(scene);
    m.accept(d.next());
    assert.equal(m.state.approach, false, scene);
  }
});
test("situational priority, no automated action and no stale values on loss", () => {
  const m = new Session();
  const d = new Demo();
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
test("downed actor recovers even when a change of seat occurs on the same frame", () => {
  const m = new Session(),
    d = new Demo();
  for (const c of ["down", "away", "normal"]) {
    d.select(c);
    m.accept(d.next());
  }
  assert.equal(m.state.down, false);
  assert.equal(m.view, "flight");
});
test("20 Hz ship changes break the next one-second history segment; walking does not interrupt pulse", () => {
  const m = new Session(),
    d = new Demo();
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
    d = new Demo();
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
    d = new Demo();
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
test("hydrogen endurance requires an uninterrupted, falling sample window", () => {
  const m = new Session(),
    d = new Demo();
  for (let i = 0; i < 8; i++) m.accept(d.next());
  assert.equal(m.state.endurance, null);
  for (let i = 0; i < 23; i++) m.accept(d.next());
  assert.ok(m.state.endurance > 0);
  const refuel = d.next();
  refuel.vehicle.state.flight.instruments.hydrogen_fuel = 1;
  m.accept(refuel);
  assert.equal(m.state.endurance, null);
  m.disconnect();
  m.accept(d.next());
  assert.equal(m.state.endurance, null);
});
test("shield alarm debounce, hysteresis, cooldown and missing readings", () => {
  const m = new Session();
  const d = new Demo();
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
  const d = new Demo();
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
test("only explicit actions spend stock; vessel order intersects the current list", () => {
  const d = new Demo();
  const raw = d.next();
  const list = d.actions;
  const s = normalize(raw);
  assert.equal(allowed(s, list, "bogus"), false);
  assert.equal(allowed(s, list, "v_lights", 500), false);
  assert.equal(allowed(s, list, "v_invoke_ping", 500), true);
  assert.equal(allowed(s, list, "v_invoke_ping", 10001), false);
  assert.equal(allowed(normalize(fixture("away")), list, "v_lights"), false);
  assert.equal(allowed(normalize(fixture("down")), list, "v_lights"), false);
  assert.deepEqual(arrange(["a", "b", "c"], ["c", "c", "gone"]), ["c", "a", "b"]);
  d.select("alert");
  assert.equal(d.trigger("demo_decoy", 0, 1000), 1);
  assert.equal(d.trigger("demo_decoy", 0, 1050), 4);
  assert.equal(normalize(d.next()).decoy, 47);
  d.select("lost");
  assert.equal(d.trigger("demo_decoy", 0, 5000), 7);
});
