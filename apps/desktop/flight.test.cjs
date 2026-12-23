const { test } = require("node:test");
const assert = require("node:assert/strict");
const { FrameFixture } = require("./telemetry_fixture.cjs");
const { Session } = require("./session_fixture.cjs");
const { interpolate } = require("./web/hud.js");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const { createHash } = require("node:crypto");
const catalog = require("../../packages/action-catalog/catalog.json");

test("desktop embeds labels and feedback, never live actions, simulation or sample frames", () => {
  const html = readFileSync(join(__dirname, "web", "index.html"), "utf8");
  const embedded = html.match(/<script id="catalog" type="application\/json">([\s\S]+?)<\/script>/);
  assert.ok(embedded);
  const { feedback: buttons, labels, protected: protectedIds } = JSON.parse(embedded[1]);
  assert.deepEqual(Object.keys(labels), [
    ...Object.keys(catalog.actions),
    ...Object.keys(catalog.desktopLabels),
  ]);
  assert.deepEqual(
    new Set(protectedIds),
    new Set([
      "v_emergency_exit",
      ...Object.keys(catalog.actions).filter((id) => catalog.actions[id].holdToConfirm),
    ]),
  );
  assert.equal(labels.v_atc_request, catalog.actions.v_atc_request.label);
  assert.doesNotMatch(html, /openWrist|id="wrist"|腕端/);
  assert.deepEqual(buttons, catalog.desktop);
  for (const id of Object.keys(buttons)) {
    assert.ok(catalog.actions[id]);
    assert.ok(!catalog.actions[id].holdToConfirm);
  }
  assert.doesNotMatch(html, /id="(scene|offline)"|demo\.js|演练/);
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

test("a new session starts empty, with no synthetic ship, stock, alerts or history", () => {
  const m = new Session();
  assert.equal(m.history.length, 0);
  assert.equal(m.log.length, 0);
  assert.equal(m.alarms.length, 0);
  assert.equal(m.state.pilot, false);
  assert.equal(m.state.decoy, null);
  assert.equal(m.state.speed, null);
  assert.equal(m.state.time, null);
});

test("the packaged web directory contains no test source or synthetic inputs", () => {
  const web = join(__dirname, "web");
  for (const file of require("node:fs")
    .readdirSync(web)
    .filter((name) => /\.(?:js|cjs|html)$/.test(name))) {
    assert.doesNotMatch(
      readFileSync(join(web, file), "utf8"),
      /class (Demo|FrameFixture)|demo_|mk2Toggle|模拟释放|连续演练|苍隼 VX-07/,
    );
  }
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
  const d = new FrameFixture(),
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
  const d = new FrameFixture(),
    m = new Session();
  for (const scene of ["alert", "alert", "normal", "alert"]) {
    d.select(scene);
    m.accept(d.next());
  }
  assert.equal(m.stats.missiles, 2);
  assert.equal(m.state.noise, 5);
  assert.equal(m.state.decoy, 48);
  d.values.decoy--;
  m.accept(d.next());
  assert.equal(m.state.missile, true);
  assert.equal(m.state.decoy, 47);
  assert.equal(m.stats.decoy, 1);
});
test("missing and empty stock remain distinct and disconnect clears current data", () => {
  const d = new FrameFixture(),
    m = new Session();
  d.values.noise = 0;
  m.accept(d.next());
  assert.equal(m.state.noise, 0);
  d.select("partial");
  m.accept(d.next());
  assert.equal(m.state.noise, null);
  m.disconnect();
  assert.equal(m.state.decoy, null);
  assert.equal(m.state.speed, null);
  assert.equal(m.state.pilot, false);
});
test("log is ordered and discloses truncation", () => {
  const m = new Session();
  for (let i = 0; i < 200; i++) m.record("操控", "模拟");
  assert.equal(m.log.length, 100);
  assert.ok(m.dropped >= 100);
  assert.ok(m.log.every((e, i) => !i || e.id < m.log[i - 1].id));
});
