const { test } = require("node:test");
const assert = require("node:assert/strict");
const { Demo } = require("./web/demo.js");
const { Session } = require("./web/session.js");
const { interpolate } = require("./web/hud.js");

test("display only: north crossing takes the short arc and never extrapolates", () => {
  const a = Object.freeze({ heading: 359, speed: 120, radar: 0, g: 1 });
  const b = Object.freeze({ heading: 1, speed: 150, radar: 3, g: 2 });
  const mid = interpolate(a, b, 0.5);
  assert.equal(mid.heading, 0);
  assert.equal(interpolate(b, a, 0.5).heading, 0);
  assert.equal(mid.speed, 135);
  assert.equal(mid.radar, 1.5);
  assert.equal(interpolate(a, b, 3).speed, 150);
  assert.equal(interpolate(a, b, -1).speed, 120);
});
test("unknowns, alarms and discrete flags are never interpolated into telemetry", () => {
  const old = { speed: 122, radar: null, heading: 47, vertical: -3 };
  const current = { speed: null, radar: 0, heading: null, vertical: -5, landed: true, missile: true };
  const p = interpolate(old, current, 0.25);
  assert.equal(p.speed, null);
  assert.equal(p.radar, 0);
  assert.equal(p.heading, null);
  assert.equal(p.vertical, -3.5);
  assert.equal(current.vertical, -5);
  assert.ok(!("landed" in p) && !("missile" in p));
});

test("initial simulated history drives statistics and stays bounded", () => {
  const d = new Demo(),
    m = new Session();
  for (let i = 0; i <= 60; i++) m.accept(d.next());
  assert.equal(m.history.length, 61);
  assert.equal(m.stats.flight, 60);
  assert.equal(
    m.stats.distance,
    m.history.slice(1).reduce((sum, p, i) => sum + (m.history[i].speed + p.speed) / 2, 0),
  );
  for (let i = 0; i < 300; i++) m.accept(d.next());
  assert.equal(m.history.length, 61);
  assert.equal(m.stats.flight, 360);
  assert.ok(m.stats.maxSpeed >= Math.max(...m.history.map((p) => p.speed)));
});
test("warning transitions never operate controls or spend charges", () => {
  const d = new Demo(),
    m = new Session();
  for (const scene of ["alert", "alert", "normal", "alert"]) {
    d.select(scene);
    m.accept(d.next());
  }
  assert.equal(m.stats.missiles, 2);
  assert.equal(m.state.noise, 5);
  assert.equal(m.state.decoy, 48);
  assert.equal(d.trigger("demo_decoy", 0, 100), 1);
  m.accept(d.next());
  assert.equal(m.state.missile, true);
  assert.equal(m.state.decoy, 47);
  assert.equal(d.trigger("demo_noise", 0, 150), 4);
});
test("inventory and switches guard missing or exhausted stock and loss of seat", () => {
  const d = new Demo();
  for (let i = 1; i <= 5; i++) assert.equal(d.trigger("demo_noise", 0, i * 1500), 1);
  assert.notEqual(d.trigger("demo_noise", 0, 10000), 1);
  assert.notEqual(d.trigger("invalid", 0, 11000), 1);
  for (const state of ["away", "lost", "menu", "down"]) {
    d.select(state);
    assert.notEqual(d.trigger("v_lights", 0, 12000), 1);
  }
  d.select("normal");
  assert.equal(d.trigger("v_toggle_landing_system", 0, 15000), 1);
  assert.equal(d.next().vehicle.state.flight.state.gear, 3);
});
test("log is ordered and discloses truncation", () => {
  const m = new Session();
  for (let i = 0; i < 200; i++) m.record("操控", "模拟");
  assert.equal(m.log.length, 100);
  assert.ok(m.dropped >= 100);
  assert.ok(m.log.every((e, i) => !i || e.id < m.log[i - 1].id));
});
