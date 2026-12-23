"use strict";
// Empty / disconnected display model. Only the native host reduces live SDK frames.
const Vega = (() => {
  const num = (x) => (Number.isFinite(x) ? x : null);
  // sc-5.0.4 fields.toml: alt and radar_alt use the same space sentinel, including FLT_MAX.
  const altitudeMeters = (x) => (Number.isFinite(x) && Math.abs(x) < 1_000_000 ? x : null);
  const clock = (t) =>
    num(t) === null
      ? "—"
      : [Math.floor(t / 3600), Math.floor(t / 60) % 60, Math.floor(t) % 60]
          .map((n) => String(n).padStart(2, "0"))
          .join(":");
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
      this.state = {
        time: null, faces: [], weapons: [], power: {}, indicators: {}, switches: {}, disabled: {}, path: [],
        approach: false, sinkWarning: false, seated: false, pilot: false, turret: false, down: false,
      };
      this.alarms = [];
      this.view = "perf";
      this.trip = null;
    }
  }
  return { Session, altitudeMeters, arrange, allowed, clock };
})();
if (typeof module !== "undefined") module.exports = Vega;
