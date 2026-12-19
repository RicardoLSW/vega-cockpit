const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const { createHash } = require("node:crypto");
const html = fs.readFileSync(path.join(__dirname, "web", "index.html"), "utf8");
const embedded = html.match(/<script id="catalog" type="application\/json">([\s\S]+?)<\/script>/);
const catalog = embedded && JSON.parse(embedded[1]);
function newFlight() {
  const model = html.match(/<script id="model">([\s\S]+?)<\/script>/);
  assert.ok(model, "Dashboard must have an offline flight model");
  return vm.runInNewContext(`${model[1]}\nnew Flight()`, { catalog });
}

test("offline cockpit embeds exactly the catalog used by the MK2 generator", () => {
  assert.ok(catalog, "Missing offline MK2 catalog");
  const source = path.join(__dirname, "../../packages/action-catalog/catalog.json");
  assert.deepEqual(catalog, JSON.parse(fs.readFileSync(source, "utf8")));
  assert.equal(Object.keys(catalog.feedback).length, 29);
  const withFeedback = Object.values(catalog.actions).filter((item) => item.feedback);
  assert.equal(withFeedback.length, 61);
  for (const item of withFeedback) assert.ok(catalog.feedback[item.feedback]?.path);
});

test("every v1.1 MK2 position and Chinese label/glyph survives migration", () => {
  assert.ok(catalog, "Missing offline MK2 catalog");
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

test("the virtual MK2 and quick controls share state, including inverted decoupling", () => {
  const f = newFlight();
  const start = f.log.length;
  assert.equal(f.pressDeck("v_toggle_landing_system"), true);
  assert.equal(f.switches.gear, true);
  assert.equal(f.log.length, start + 1);
  assert.equal(f.pressDeck("v_deploy_landing_system"), false, "already deployed");
  assert.equal(f.log.length, start + 1);
  f.toggle("gear");
  assert.equal(f.deckState("v_toggle_landing_system").active, false);
  assert.equal(f.pressDeck("v_ifcs_vector_decoupling_on"), true);
  assert.equal(f.switches.coupled, false);
  assert.equal(f.pressDeck("v_ifcs_vector_decoupling_off"), true);
  assert.equal(f.switches.coupled, true);
  for (const [id, key] of [
    ["v_lights", "lights"],
    ["v_light_amplification_toggle", "night"],
    ["v_ifcs_toggle_gforce_safety", "gsafe"],
  ]) {
    const before = f.switches[key];
    assert.equal(f.pressDeck(id), true);
    assert.equal(f.switches[key], !before);
  }
});

test("no hardware, hold, protected, unknown, or offline command is dispatched", () => {
  const f = newFlight();
  assert.ok(catalog, "Missing offline MK2 catalog");
  const before = JSON.stringify(f);
  for (const id of [
    "v_eject",
    "v_self_destruct",
    "v_jettison_volatile_cargo",
    "v_invoke_ping",
    "音量加",
    "__proto__",
    "constructor",
    "",
    "decoy",
    "noise",
    "cruise",
  ]) {
    assert.equal(f.pressDeck(id), false);
  }
  assert.equal(JSON.stringify(f), before);
  for (const scene of ["away", "lost"]) {
    f.select(scene);
    for (const id of Object.keys(catalog.actions)) {
      assert.equal(f.deckState(id), null);
      assert.equal(f.pressDeck(id), false);
    }
  }
  f.select("normal");
  assert.equal(Object.keys(catalog.actions).filter((id) => f.deckState(id)).length, 13);
  assert.equal(f.deckState("v_lights").active, false);
});
test("initial simulated history drives statistics", () => {
  const f = newFlight();
  assert.equal(f.history.length, 61);
  assert.equal(f.seconds, 60);
  assert.equal(
    f.distance,
    f.history.slice(1).reduce((sum, p, i) => sum + (f.history[i].speed + p.speed) / 2, 0),
  );
  for (let i = 0; i < 300; i++) f.tick();
  assert.equal(f.history.length, 61);
  assert.equal(f.history.at(-1).t, 360);
  assert.ok(f.maxSpeed >= Math.max(...f.history.map((p) => p.speed)));
});
test("warning transitions do not operate controls or spend charges", () => {
  const f = newFlight();
  const start = JSON.stringify([f.stock, f.switches]);
  f.select("alert");
  f.select("alert");
  for (let i = 0; i < 100; i++) f.tick();
  assert.equal(f.alerts, 1);
  assert.equal(JSON.stringify([f.stock, f.switches]), start);
  f.select("normal");
  f.select("alert");
  assert.equal(f.alerts, 2);
  assert.equal(f.fire("decoy", 100), true);
  assert.equal(f.scene, "alert");
  assert.equal(f.stock.decoy, 47);
  assert.equal(f.fire("noise", 150), false);
  assert.equal(f.stock.noise, 5);
});
test("inventory, timing guards, and zero counts", () => {
  const f = newFlight();
  for (let i = 1; i <= 5; i++) assert.equal(f.fire("noise", i * 1500), true);
  assert.equal(f.fire("noise", 10000), false);
  assert.equal(f.fire("invalid", 11000), false);
  assert.equal(f.stock.noise, 0);
  assert.equal(f.stock.decoy, 48);
});
test("absent data and loss of seat or telemetry never become zero or a false all-clear", () => {
  const f = newFlight();
  f.select("alert");
  f.select("partial");
  assert.equal(f.frame.misl, null);
  assert.equal(f.frame.quantum, null);
  assert.equal(f.frame.noise, null);
  assert.equal(f.fire("noise", 1234), false);
  assert.equal(f.frame.decoy, 48);
  for (const state of ["away", "lost"]) {
    f.select(state);
    f.tick();
    assert.equal(f.frame, null);
    assert.equal(f.fire("decoy", 2345), false);
    assert.equal(f.toggle("gear"), false);
    assert.equal(f.seconds, 60);
  }
  f.select("normal");
  assert.equal(f.frame.misl, 1);
  assert.equal(f.frame.decoy, 48);
  assert.equal(f.toggle("gear"), true);
  assert.equal(f.switches.gear, true);
  assert.equal(f.toggle("invalid"), false);
});
test("bounded log is ordered and discloses truncation", () => {
  const f = newFlight();
  for (let i = 0; i < 200; i++) f.toggle("lights");
  assert.equal(f.log.length, 100);
  assert.ok(f.dropped >= 100);
  assert.ok(f.log.every((e, i) => !i || e.id < f.log[i - 1].id));
});
