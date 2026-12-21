"use strict";
// Geometry for the local display only. The drawings never invoke a game action.
const Hud = (() => {
  const paths = {
    flight: "M12 2 2 19l10-5 10 5Z M12 8v6m0 4v4",
    combat: "M12 2 21 6v6l-4 6-5 4-5-4-4-6V6Z M6.5 8l5.5-2 5.5 2M12 9v9",
    engineering: "M7 2h10l5 10-5 10H7L2 12Z M12 7l4.5 2.5v5L12 17l-4.5-2.5v-5ZM12 3v4m-9 5h4m10 0h4m-9 5v4",
    quantum: "M4 14A8.5 8.5 0 0 1 18 5M20 10A8.5 8.5 0 0 1 6 19M2 20l8-11 12-5-8 11Z M10 13l4-2",
    mission: "M5 4h4V2h6v2h4v17H5ZM9 4v2h6V4M9 11h6m-6 4h4",
    life: "M2 12h5l2-6 4 13 3-9 2 2h4M4 8V4h4m8 0h4v4M4 16v4h4m8 0h4v-4",
    deck: "M3 3h7v7H3ZM14 3h7v7h-7ZM3 14h7v7H3ZM14 14h7v7h-7Z",
    perf: "M3 18V6M7 15l4-5 4 3 6-8M3 20h18",
    log: "M3 6h18v4H3ZM5 10v10h14V10M9 14h6M6 3h12",
    wrist: "M8 2h8l1 4H7Zm0 20h8l1-4H7ZM5 6h14v12H5ZM9 12l3-3 3 3-3 3Z",
    settings: "M3 6h4m4 0h10M3 12h12m4 0h2M3 18h6m4 0h8M7 4h4v4H7zm8 6h4v4h-4zm-6 6h4v4H9Z",
    limit: "M2 15a10 10 0 0 1 20 0M12 15l4-9m-12 9h16M6 20h12",
    ping: "M11 13h2M8 16a6 6 0 1 1 8 0M5 19a10 10 0 1 1 14 0M12 14v8",
    gear: "M12 3v12M6 3h12M4 9h16m-13 0-3 8m13-8 3 8M2 17h4v4H2Zm16 0h4v4h-4ZM10 15h4v5h-4Z",
    doors: "M3 20V4h18v16ZM12 4v16M5 12h4m6 0h4",
    lock: "M5 10h14v11H5Zm3 0V7a4 4 0 0 1 8 0v3m-4 4v3",
    lights: "M4 6h6l3 4v4l-3 4H4L2 9ZM16 8l5-3m-5 7h6m-6 4 5 3",
    cruise: "M2 17a10 10 0 1 1 20 0M12 15l6-9M4 14h2m2-6 1 2m3-5v3M7 20h10",
    coupled: "M8 8l3-3a5 5 0 0 1 8 8l-3 3m0-8-8 8m0-8-3 3a5 5 0 0 0 8 8l3-3",
    night: "M2 12q10-14 20 0-10 14-20 0ZM13 8a4 4 0 1 0 3 6q-5 0-3-6Z",
    gsafe: "M5 5h14l2 6-9 11-9-11ZM15 9h-6v5h6v-2h-3",
    powerplants: "M5 5h5l-2 7h5l-2 9 9-13h-6l2-6H9Z",
    engines: "M5 3h14l-2 10H7ZM5 7h14m-7 9v6m-4-6-1 4m9-4 1 4",
    weapons: "M2 11h4l2-4h8v3h6v4h-8l-4 4H6l1-4H2ZM9 11h4m5-5v4",
    coolers: "M12 2v20M3 7l18 10M3 17 21 7M9 4l3 3 3-3m-6 16 3-3 3 3M3 11l4-2-1-4m12 14-1-4 4-2",
    life_support: "M10 4v11q-1 5-7 4V12L7 6h3zm4 0v11q1 5 7 4V12l-4-6h-3z",
    gravity_generators: "M3 9h18M12 2v15M7 12l5 5 5-5M4 21h16",
    sensors: "M2 12a10 10 0 0 1 20 0M6 12a6 6 0 1 1 12 0M12 11l4 9H8Z",
    shield_generators: "M3 6l9-4 9 4v7l-9 9-9-9Zm9 0v11M7 11h10",
    shield_emitters: "M2 9q10-11 20 0M5 12q7-8 14 0M8 15q4-5 8 0m-4 1v6M8 22h8",
    decoy: "M12 8v8m-4-4h8M3 12H1m22 0h-2M12 3V1m0 22v-2M5 5l3 3m8 8 3 3M5 19l3-3m8-8 3-3",
    noise: "M2 9v6m4-9v12m4-16v20m4-14v8m4-11v14m4-10v6",
    fuel: "M4 21V3h11v18M2 21h15M7 6h5v4H7Zm8 6h3v5q3 3 3-1V8l-3-3",
    location: "M12 22 5 13A8 8 0 1 1 19 13ZM9 9a3 3 0 1 1 6 0 3 3 0 1 1-6 0",
    person: "M9 3h6l3 4-1 6-5 3-5-3-1-6ZM7 8h10M3 22v-3l6-3m6 0 6 3v3",
  };
  const icon = (name) =>
    `<svg class="glyph" viewBox="0 0 24 24" aria-hidden="true"><path d="${paths[name] || paths.flight}"/></svg>`;
  const ticks = (count, fn) => Array.from({ length: count }, (_, j) => fn(j)).join("");
  // Translate existing strips; regenerate marks only at tile boundaries, never for every frame.
  const compass = `<svg class="tape" viewBox="0 0 600 44" aria-hidden="true"><g id="headingTicks"></g><path d="M2 32H598" opacity=".5"/><path d="M293 38h14l-7-9Z" fill="var(--amber)" stroke="none"/></svg><b><small>HDG</small> <span id="degrees"></span></b>`;
  const speedTape = `<svg viewBox="0 0 68 116" class="speedTape" aria-hidden="true"><g id="speedTicks"></g><path d="M63 52l-9 6 9 6z" fill="var(--amber)" stroke="none"/></svg>`;
  function moveTape(group, reading, horizontal) {
    if (group.reading === reading) return;
    group.reading = reading;
    const valid = Number.isFinite(reading);
    group.parentNode.style.visibility = valid ? "" : "hidden";
    if (!valid) return;
    const pitch = horizontal ? 5 : 10;
    const center = Math.round(reading / (pitch * 4)) * pitch * 4;
    if (group.center !== center) {
      group.center = center;
      group.innerHTML = ticks(horizontal ? 33 : 19, (j) => {
        const delta = (j - (horizontal ? 16 : 9)) * pitch;
        const tick = center + delta;
        if (horizontal) {
          const label = (tick + 360) % 360,
            x = 300 + delta * 4.6;
          const cardinal = { 0: "北", 90: "东", 180: "南", 270: "西" }[label];
          return `<path d="M${x} 32v-${label % 15 ? 6 : 12}"/>${label % 15 ? "" : `<text x="${x}" y="15">${cardinal || label}</text>`}`;
        }
        if (tick < 0) return "";
        const y = 58 - delta * 1.05;
        return `<path d="M39 ${y}h${tick % 20 ? 7 : 14}"/>${tick % 20 ? "" : `<text x="34" y="${y + 4}">${tick}</text>`}`;
      });
    }
    group.setAttribute(
      "transform",
      horizontal ? `translate(${(center - reading) * 4.6} 0)` : `translate(0 ${(reading - center) * 1.05})`,
    );
  }
  // Front elevation against a single radar datum. Neither terrain nor pad geometry is available.
  function approach(radar, gear, warning) {
    const valid = Number.isFinite(radar) && radar >= 0;
    const mark = valid ? 236 - 2.4 * Math.min(50, radar) : 166;
    const ink = warning ? "var(--danger)" : "var(--cyan)";
    const grid =
      ticks(17, (i) => `<path d="M${(i - 8) * 22} 201L${(i - 8) * 54} 293"/>`) +
      [201, 207, 215, 224, 236, 251, 270, 293].map((y) => `<path d="M-245 ${y}H245"/>`).join("");
    const scale = ticks(
      11,
      (i) => `<path d="M-229 ${236 - i * 12}h${i % 2 ? 6 : 12}m${i % 2 ? 446 : 434} 0h${i % 2 ? 6 : 12}"/>
      ${i % 2 ? "" : `<text x="-238" text-anchor="end" y="${240 - i * 12}">${i * 5}</text>`}`,
    );
    return `<svg viewBox="-270 0 540 300" aria-hidden="true">
      <defs>
        <radialGradient id="flare"><stop stop-color="${ink}" stop-opacity=".48"/><stop offset="1" stop-color="${ink}" stop-opacity="0"/></radialGradient>
        <linearGradient id="canopy" x2="0" y2="1"><stop stop-color="#a0faff"/><stop offset=".18" stop-color="#1fa4c3"/><stop offset=".8" stop-color="#0a233b"/></linearGradient>
        <pattern id="fins" width="4" height="5" patternUnits="userSpaceOnUse"><rect width="4" height="5" fill="#071828"/><path d="M1 0v5" stroke="#2497bb"/></pattern>
        <g id="wing" stroke-linejoin="round">
          <path d="M63-57 84-107 96-109 92-49M102-53l53-30 10 1-22 32" fill="#154d68"/>
          <path d="M74-64l13-38h5l-4 43M109-54l49-26" fill="none"/>
          <path d="M31-39 52-64 108-62 182-54l13-5 14 4-5 11-88 9-71 8Z" fill="#0d405b"/>
          <path d="M111-59l79 7-72 7Zm-2 9 33 1m13-6 3 8m11-7 3 6M189-53l13 2-6 3h-8Z" fill="#1c6174"/>
          <path d="M4-42 37-78 64-70 78-76 111-70 121-54 113-32 79-28 53-34 28-26Z" fill="#0b324c"/>
          <path d="M23-42 40-74 50-69 57-52 48-39ZM63-62 79-72 108-67 117-54 110-36 76-33 68-41Z" fill="#17667c"/>
          <path d="M72-56 79-64 105-62 111-54 106-42 81-40Z" fill="url(#fins)"/>
          <path d="M120-38h34v5h-32zm23 5h6v4h-6zM65-48l-4 9-11 3M43-68l6 17-6 7" fill="#15465c"/>
          <path d="M85-69l14 1m93 17h10M39-42l9-2" stroke="#c2ffff" stroke-width="3"/>
          <g transform="translate(77 -30) scale(1 ${gear === 3 ? 1 : 0.51})" stroke="var(--amber)">
            <path d="M0 0h6l12 24h-6zm12 21L0 8-13 0M8 24h17l6 5H7Z" fill="#28373a"/>
            <path d="M7 29h24" stroke-width="2"/>
          </g>
        </g>
      </defs>
      <g stroke="#519bb2" opacity=".55" fill="none"><path d="M-226 62V32h41M226 62V32h-41M0 5v30M-192 16h384"/>
        <path stroke-dasharray="2 6" d="M0 36V236"/></g>
      ${
        valid
          ? `<g class="datum ${warning ? "danger" : ""}">
        <g opacity=".45">${grid}</g><ellipse cx="0" cy="236" rx="211" ry="54" fill="url(#flare)" stroke="none"/>
        <ellipse cy="236" rx="158" ry="29" stroke-dasharray="86 10 2 10"/><ellipse cy="236" rx="134" ry="23" stroke="${ink}"/>
        <path d="M-229 236H229" stroke="${ink}"/><path id="dropLines" d="M-96 ${mark}V236M96 ${mark}V236" stroke="${ink}" stroke-dasharray="4 4"/>
        <g stroke="#83bccc" font-family="monospace" font-size="13" fill="var(--dim)" stroke-width=".5">${scale}</g>
        <path id="altMark" d="M-235 ${mark}h32m406 0h32" stroke-width="3" stroke="${ink}"/>
      </g>`
          : ""
      }
      <g id="shuttle" class="shuttle" transform="translate(0 ${mark})" stroke="#92f8ff" stroke-width="1.35">
        <use href="#wing"/><use href="#wing" transform="scale(-1 1)"/>
        <path d="M-54-42-38-70-24-88-13-94H13L24-88 38-70 54-42 26-24H-26Z" fill="#10516b"/>
        <path d="M-34-66-18-88H18L34-66 22-57H-22Z" fill="url(#canopy)"/>
        <path d="M-16-86l-7 29M16-86l7 29M0-86v26M-47-42l22 9h50l22-9M-29-51h58l-11 12h-36Z" fill="#072336"/>
        <path d="M-16-29H16" stroke-width="3"/><path d="M-28-48h7m42 0h7" stroke="var(--amber)" stroke-width="3"/>
      </g>
      <text text-anchor="middle" y="287" font-size="13" letter-spacing="2" fill="var(--dim)">${!valid ? "雷达高度未知" : radar > 50 ? "高度示意 · 超出 50 m 量程" : "高度示意 · 非地形"}</text>
    </svg>`;
  }
  // A parallel projection of the project's own generic airframe; not a component-position feed.
  function blueprint() {
    const machine = document.getElementById("airframe").content.querySelector("svg").cloneNode(true);
    machine.setAttribute("viewBox", "-270 -195 540 390");
    machine.querySelector(".reticle").remove();
    machine.querySelector("#arcs").remove();
    const hull = machine.querySelector("#hullShape");
    machine.querySelector("defs").append(hull);
    const rings = ticks(4, (i) => `<ellipse rx="${110 + i * 41}" ry="${60 + i * 23}" cy="19"/>`);
    const layers = ticks(
      5,
      (j) =>
        `<use href="#hullShape" y="${4 - j}" transform="translate(0 ${22 - j * 6}) scale(1.48 .9) rotate(56)" opacity="${j === 4 ? 1 : 0.13}"/>`,
    );
    machine.insertAdjacentHTML(
      "beforeend",
      `<g class="orbits">${rings}<path d="M-265 0H265M0-170V170M-200 84 200-84M-200-84 200 84"/></g>${layers}<g id="busMap"></g>`,
    );
    return machine.outerHTML;
  }
  const anchors = {
    powerplants: [-49, 20],
    engines: [-161, 26],
    weapons: [101, 9],
    coolers: [-10, 95],
    life_support: [46, -18],
    gravity_generators: [-90, 71],
    sensors: [145, -54],
    shield_generators: [-106, -9],
    shield_emitters: [-38, -79],
  };
  function nodes(power, chosen) {
    return Object.entries(anchors)
      .map(([name, [x, y]], i) => {
        const state = power[name] == null ? "unknown" : power[name] ? "on" : "off";
        const active = name === chosen;
        const label =
          name === "engines" ||
          name === "shield_generators" ||
          name === "shield_emitters" ||
          name === "gravity_generators" ||
          name === "powerplants"
            ? -219
            : 219;
        const dy = [-100, 65, 40, 119, -64, 133, -130, -41, -143][i];
        const dx = label < 0 ? -1 : 1;
        return `<g data-node="${name}" data-state="${state}" class="${active ? "selected" : ""}">
        <path d="M${x} ${y}L${x + dx * 18} ${y} ${label - dx * 32} ${dy}H${label}"/>
        <circle cx="${x}" cy="${y}" r="${active ? 12 : 6}"/><circle class="pin" cx="${x}" cy="${y}" r="${active ? 5 : 2.5}"/>
        <rect x="${label + dx * 15 - 13}" y="${dy - 10}" width="26" height="20"/><text x="${label + dx * 15}" y="${dy + 4.5}">0${i + 1}</text>
      </g>`;
      })
      .join("");
  }
  // Decorative location glyph, never a position fix or an orbital trajectory.
  const globe = `<svg class="globe" viewBox="-160 -130 320 260" aria-hidden="true">
    <defs><radialGradient id="azimuth" cx=".35" cy=".3" r=".72"><stop stop-color="#5be7ff" stop-opacity=".07"/><stop offset=".77" stop-color="#00bcf5" stop-opacity=".27"/><stop offset="1" stop-color="#89fdff" stop-opacity=".65"/></radialGradient></defs>
    <g transform="rotate(17)"><circle r="94" fill="url(#azimuth)"/>${ticks(9, (i) => `<ellipse rx="${94 * Math.cos((i * Math.PI) / 18)}" ry="94"/>`)}${ticks(15, (i) => `<path d="M${-94 * Math.cos((i - 7) * 0.2)} ${94 * Math.sin((i - 7) * 0.2)}h${188 * Math.cos((i - 7) * 0.2)}"/>`)}</g>
    <circle r="105" stroke-dasharray="1 5"/><circle r="114" stroke-dasharray="98 21.38"/><ellipse rx="158" ry="33" transform="rotate(-21)"/>
    <path d="M-10 -117l10 9 10-9M-10 117l10-9 10 9M-125 0h42m166 0h42" stroke-width="2"/>
  </svg>`;
  const helmet = `<svg viewBox="0 0 320 230" aria-hidden="true" class="helmet">
    <defs>
      <linearGradient id="visor" x1=".4" y1="0" x2=".62" y2="1"><stop stop-color="#37d6f5" stop-opacity=".5"/><stop offset=".58" stop-color="#04101a"/><stop offset="1" stop-color="#146280"/></linearGradient>
      <g id="suitHalf" stroke-linejoin="round"><path d="M160 19 128 25 110 38 98 64 95 115 103 142 125 166 140 175H160" fill="#073245"/>
        <path d="M160 26 131 30 119 40 128 48 160 45M109 60l13-9-9-8-11 17-3 24 5 13 5-20M98 80l-10 9-2 25 10 17 6-7-5-13zM103 112l16 9 17 32-19-11-11-15z"/>
        <path d="M115 149 111 163 72 180 57 197 45 218H160V174L141 175ZM104 172l31 19 25 3m-68-14 34 22 34 4m-49-43 31 17 18 3"/>
        <path d="M160 125 143 126 134 143 146 165H160M144 152h16m-14 5h14m-7-9v-18h7M81 182l-16 18 3 15 9-21 11-8zm-4 35 12-22 23 14"/>
      </g>
    </defs>
    <circle r="100" cx="160" cy="115" stroke-dasharray="1 4"/><circle r="109" cx="160" cy="115" stroke-dasharray="62 24" opacity=".5"/>
    <use href="#suitHalf"/><use href="#suitHalf" transform="translate(320) scale(-1 1)"/>
    <path fill="url(#visor)" d="M111 64 128 52 160 49 192 52 209 64 213 100 202 111 178 119H142L118 111 107 100Z"/>
    <path d="M113 73l14-12 25-4m-34 20 8-6m78 2-10-9M5 126h42l40-24m146 0 40 24h42M32 135h26m204 0h26M17 111h22m242 0h22"/>
  </svg>`;
  // Only continuous flight readings can be blended. Never mutate or extrapolate SDK values.
  const instruments = ["heading", "speed", "radar", "altitude", "vertical", "g"];
  function interpolate(from, to, progress) {
    const t = Math.min(1, Math.max(0, progress));
    const output = {};
    for (const k of instruments) {
      const a = from?.[k],
        b = to[k];
      if (!Number.isFinite(a) || !Number.isFinite(b) || t === 1) {
        output[k] = b;
        continue;
      }
      output[k] = k === "heading" ? (a + (((b - a + 540) % 360) - 180) * t + 360) % 360 : a + (b - a) * t;
    }
    return output;
  }
  return {
    icon,
    compass,
    speedTape,
    moveTape,
    blueprint,
    nodes,
    globe,
    helmet,
    approach,
    instruments,
    interpolate,
  };
})();
if (typeof module !== "undefined") module.exports = Hud;
