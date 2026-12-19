const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
function newFlight() {
  const html = fs.readFileSync(require("node:path").join(__dirname, "web", "index.html"), "utf8");
  const model = html.match(/<script id="model">([\s\S]+?)<\/script>/);
  assert.ok(model, "Dashboard must have an offline flight model");
  return vm.runInNewContext(`${model[1]}\nnew Flight()`);
}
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
