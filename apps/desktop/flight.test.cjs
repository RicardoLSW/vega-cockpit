const { test } = require("node:test");
const assert = require("node:assert/strict");
const { Demo } = require("./web/demo.js");
const { Session } = require("./web/session.js");
const { interpolate } = require("./web/hud.js");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const { createHash } = require("node:crypto");
const catalog = require("../../packages/action-catalog/catalog.json");

test("offline cockpit embeds exactly the catalog used by the MK2 generator", () => {
  const html = readFileSync(join(__dirname, "web", "index.html"), "utf8");
  const embedded = html.match(/<script id="catalog" type="application\/json">([\s\S]+?)<\/script>/);
  assert.ok(embedded, "Missing offline MK2 catalog");
  assert.deepEqual(JSON.parse(embedded[1]), catalog);
  assert.equal(Object.keys(catalog.feedback).length, 29);
  const withFeedback = Object.values(catalog.actions).filter((item) => item.feedback);
  assert.equal(withFeedback.length, 61);
  for (const item of withFeedback) assert.ok(catalog.feedback[item.feedback]?.path);
});

test("every v1.1 MK2 position and Chinese label/glyph survives migration", () => {
  const { actions, menus, hardware } = catalog;
  const pages = [];
  function visit(title, parents) {
    assert.ok(!parents.includes(title), `Cycle: ${title}`);
    const path = [...parents, title];
    const cells = menus[title].rows.flat().map((slot) => {
      if (!slot) return null;
      const [[kind, value]] = Object.entries(slot);
      if (kind === "hardware") assert.ok(hardware[value]);
      if (kind === "action") assert.ok(actions[value]);
      return { kind, value };
    });
    assert.equal(cells.length, 15);
    pages.push({ path, cells });
    for (const cell of cells) if (cell?.kind === "menu") visit(cell.value, path);
  }
  visit("首页", []);
  assert.equal(pages.length, 64);
  assert.equal(pages.flatMap((page) => page.cells).filter(Boolean).length, 895);
  // Captured from the pre-refactor v1.1 generator with StarDeck v1.0.1, excluding random UUIDs.
  const digest = (value) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
  assert.equal(digest(pages), "2f16579becf1f3ef68a55ad2c44258aabf208cf24b34c85254f9c452c1facaf2");
  const names = Object.keys(actions)
    .sort()
    .map((id) => [id, actions[id].label, actions[id].glyph]);
  assert.equal(names.length, 175);
  assert.equal(digest(names), "96a40d636a92a8dc8ad9fcff1aedebd523ad721881508ac733dcded0e74dd354");
});

test("MK2 and quick controls share switches and cooldown, including inverted decoupling", () => {
  const d = new Demo(),
    m = new Session();
  assert.equal(d.pressMk2("v_toggle_landing_system", 0), true);
  m.accept(d.next());
  assert.equal(m.state.switches.gear, true);
  assert.equal(d.trigger("v_lights", 0, 100), 4);
  assert.equal(d.pressMk2("v_deploy_landing_system", 1000), false, "already deployed");
  assert.equal(d.trigger("v_toggle_landing_system", 0, 1000), 1);
  assert.equal(d.mk2State("v_toggle_landing_system").active, false);
  assert.equal(d.pressMk2("v_ifcs_vector_decoupling_on", 1100), false);
  assert.equal(d.pressMk2("v_ifcs_vector_decoupling_on", 2000), true);
  assert.equal(d.values.coupled, false);
  assert.equal(d.pressMk2("v_ifcs_vector_decoupling_off", 3000), true);
  assert.equal(d.values.coupled, true);
  for (const [id, key] of [
    ["v_lights", "lights"],
    ["v_light_amplification_toggle", "night"],
    ["v_ifcs_toggle_gforce_safety", "gsafe"],
  ]) {
    const before = d.values[key];
    assert.equal(d.pressMk2(id, d.ready), true);
    m.accept(d.next());
    assert.equal(m.state.switches[key], !before);
  }
});

test("MK2 accepts only explicit simulator bindings and never acts outside manual piloting", () => {
  const d = new Demo();
  const ids = Object.keys(catalog.actions);
  assert.equal(ids.filter((id) => d.mk2State(id)).length, 13);
  const before = JSON.stringify(d);
  for (const id of [
    "v_eject",
    "v_self_destruct",
    "v_jettison_volatile_cargo",
    "v_invoke_ping",
    "v_power_toggle",
    "音量加",
    "__proto__",
    "constructor",
    "",
    "demo_decoy",
    "demo_noise",
    "demo_cruise",
  ]) {
    assert.equal(d.pressMk2(id, 1000), false, id);
  }
  assert.equal(JSON.stringify(d), before);
  for (const scene of ["away", "lost", "turret", "down", "dead", "menu", "revive", "tour", "landing", "sink"]) {
    d.select(scene);
    for (const id of ids) {
      assert.equal(d.mk2State(id), null, scene);
      assert.equal(d.pressMk2(id, 1000), false, scene);
    }
  }
  d.select("normal");
  assert.equal(d.mk2State("v_lights").active, false);
});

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
