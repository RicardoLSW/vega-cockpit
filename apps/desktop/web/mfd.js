"use strict";
(() => {
  const { Session, allowed, arrange, clock } = Vega;
  const $ = (id) => document.getElementById(id);
  const esc = (value) =>
    String(value == null || value === "" ? "—" : value).replace(
      /[&<>"']/g,
      (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "'": "&#39;", '"': "&quot;" })[c],
    );
  const formats = new Map();
  function fmt(v, unit = "", digits = 0) {
    if (!Number.isFinite(v)) return "—";
    if (!formats.has(digits))
      formats.set(
        digits,
        new Intl.NumberFormat("zh-CN", { minimumFractionDigits: digits, maximumFractionDigits: digits }),
      );
    return formats.get(digits).format(v) + unit;
  }
  function text(id, content) {
    const node = $(id);
    if (node && node.textContent !== content) node.textContent = content;
  }
  const pct = (v) => fmt(v, "%");
  const balance = (uec) => (uec == null ? null : `${uec} UEC`);
  const yes = (v, on = "开启", off = "关闭") => (v == null ? "—" : v ? on : off);
  const local = (ms) =>
    Number.isFinite(ms) ? new Date(ms).toLocaleTimeString("zh-CN", { hour12: false }) : "—";
  const put = (id, html) => {
    const el = $(id);
    if (el && el.rendered !== html) {
      el.innerHTML = html;
      el.rendered = html;
    }
  };
  const rows = (items, cls = "") =>
    `<dl class="${cls}">${items.map(([key, value]) => `<div><dt>${esc(key)}</dt><dd>${esc(value)}</dd></div>`).join("")}</dl>`;
  const value = (title, n, unit = "") =>
    `<div class="figure"><small>${esc(title)}</small><strong>${esc(n)}</strong> ${unit ? `<small>${esc(unit)}</small>` : ""}</div>`;
  const meter = (title, n) =>
    `<div class="meter"><div class="line">${esc(title)}<b>${pct(n)}</b></div><progress aria-label="${esc(title)}" max="100" value="${n ?? 0}" ${n == null ? "hidden" : ""} title="${esc(title)} ${pct(n)}"></progress></div>`;
  const { icon, interpolate } = Hud;
  const titles = {
    flight: "FLIGHT",
    fuel: "PROP",
    defence: "DEF",
    weapons: "WPN",
    supply: "POWER",
    lights: "ALERT",
    axes: "HAPTICS",
    contract: "TASK",
    events: "EVENTS",
    trend: "TRACE",
    actor: "ID",
    progress: "QD",
    route: "NAV",
    leg: "TRIP",
    location: "LOC",
    vitals: "BIO",
    environment: "ENV",
    runtime: "FPS",
    server: "SERVER",
    net: "NET",
    diagnostic: "LINK",
    stats: "LOG",
  };
  const panel = (title, id, cls = "") =>
    `<section class="panel ${cls}"><h2>${title}<span class="code">${titles[id]}</span></h2><div id="${id}"></div></section>`;
  const stack = (...children) => `<div class="stack">${children.join("")}</div>`;
  const views = {
    flight: "综合驾驶舱",
    combat: "战斗防御",
    engineering: "舰船工程",
    quantum: "量子航行",
    mission: "任务导航",
    life: "生命维持",
    deck: "操控台",
    perf: "性能监控",
    log: "黑匣子",
  };
  const powerNames = {
    powerplants: "发电机",
    engines: "引擎",
    weapons: "武器",
    coolers: "冷却器",
    life_support: "生命维持",
    gravity_generators: "重力发生器",
    sensors: "传感器",
    shield_generators: "护盾发生器",
    shield_emitters: "护盾发射器",
  };
  const signals = {
    pwr: "电源",
    thr: "推进",
    wpn: "武器",
    cool: "冷却",
    radr: "雷达",
    qdrv: "量子",
    shld: "护盾",
    misl: "导弹",
    hit: "受击",
    prox: "接近",
  };
  const states = ["未知", "正常", "关闭", "轻微 · 闪烁", "轻微", "严重 · 闪烁", "严重"];
  const statuses = [
    "无有效回执",
    "请求已受理，状态以遥测为准",
    "未知动作",
    "当前场景不可用",
    "已限频，请稍后重试",
    "操作失败",
    "不支持长按",
    "操作已被阻止",
  ];
  const connection = {
    connected: "游戏已连接",
    connecting: "正在连接",
    unauthenticated: "口令被拒绝",
    disconnected: "服务未连接",
    limited: "服务暂时限频",
    incompatible: "协议不匹配",
    stale: "遥测过期",
    lost: "遥测断流",
    idle: "未连接游戏",
  };
  const invoke = window.__TAURI_INTERNALS__?.invoke;
  const remote = !invoke && document.documentElement.hasAttribute("data-lan");
  const token = !remote && !invoke && /^#[a-f0-9]{32}$/.test(location.hash) ? location.hash.slice(1) : null;
  const buttons = JSON.parse($("catalog").textContent);
  let source = token || remote ? "mirror" : "idle",
    status = source === "mirror" ? "connecting" : "idle",
    session = new Session(),
    actions = [],
    armed = false,
    epoch = 0;
  let pin = null,
    current = "",
    timer,
    editing = false,
    first = null,
    pending = false,
    recording = 0,
    sharing = false,
    writing = null,
    publishing = false;
  let saved = [],
    replay = null,
    voiceId = 0,
    previousHaptic = 0,
    swapping = false;
  let lastUI = 0,
    lastFrame = 0,
    lastSaved = null,
    nextReady = 0;
  function pref(key, def) {
    try {
      return JSON.parse(localStorage.getItem("vega." + key)) ?? def;
    } catch {
      return def;
    }
  }
  function remember(key, data) {
    try {
      localStorage.setItem("vega." + key, JSON.stringify(data));
    } catch {
      notice("偏好仅在当前页面生效");
    }
  }
  function notice(msg) {
    clearTimeout(timer);
    $("toast").textContent = msg;
    $("toast").hidden = false;
    timer = setTimeout(() => ($("toast").hidden = true), 3200);
  }
  if (remote) {
    delete views.deck;
    delete views.log;
  }
  const nav = document.querySelector("nav");
  nav.innerHTML = Object.entries(views)
    .map(
      ([k, label], j) =>
        `<button data-view="${k}" aria-keyshortcuts="${j + 1}">${icon(k)}<b>${label}</b><small>0${j + 1}</small></button>`,
    )
    .join("");
  $("openWrist").innerHTML = icon("wrist") + "腕端";
  $("settings").innerHTML = icon("settings");
  $("apps").innerHTML = Object.entries(views)
    .map(([key, label]) => `<button data-app="${key}">${icon(key)}${label}</button>`)
    .join("");
  $("apps").onclick = (e) => {
    const key = e.target.closest("button")?.dataset.app;
    if (!key) return;
    $("wrist").close();
    navigate(key);
  };
  function toggleWrist() {
    if ($("wrist").open) return $("wrist").close();
    $("wrist").showModal();
    wrist(session.state);
  }
  $("openWrist").onclick = toggleWrist;
  $("closeWrist").onclick = toggleWrist;
  function wrist(s) {
    const task = s.contract;
    $("wristSignal").textContent = [connection[status], ...session.alarms].join("　/　");
    $("wristSignal").className = session.alarms.length ? "danger" : "";
    put(
      "wristData",
      `
      <section class="profile"><h3>${icon("person")}个人档案</h3>
        <strong>${esc(s.player)}</strong><p>${esc(s.seat || [null, "步行", "舱外活动", "就座"][s.movement])}</p>
        ${rows([
          ["余额", balance(s.uec)],
          ["犯罪等级", s.crime],
        ])}
        <h3>${icon("life")}生命体征</h3>${meter("生命值", s.health)}${meter("血氧", s.oxygen)}${rows([["心率", fmt(s.heart, " BPM")]])}
      </section>
      <section class="where"><h3>${icon("location")}当前位置</h3>${Hud.globe}<strong>${esc(s.path.at(-1))}</strong><p>${esc(s.path.slice(0, -1).join("　/　"))}</p></section>
      <section class="objective"><h3>${icon("mission")}追踪任务</h3><strong>${task ? esc(task.title) : contractHint(s)}</strong><p>${esc(task?.giver_name)}</p>
        ${rows([
          ["可见目标", task ? `${task.objectives_completed} / ${task.objectives_total}` : null],
          [
            "距截止",
            task?.ends_at_unix_ms == null ? null : clock(Math.max(0, (task.ends_at_unix_ms - s.time) / 1000)),
          ],
        ])}
        <h3>${icon("quantum")}当前目标</h3><p>${esc(task?.current_objective?.text)}</p>
      </section>`,
    );
  }
  function navigate(key) {
    if (key != null && !Object.hasOwn(views, key)) return;
    pin = key;
    if (remote) remember("lanPanel", key);
    render();
  }
  nav.onclick = (e) => {
    const key = e.target.closest("button")?.dataset.view;
    if (key) navigate(key);
  };
  $("follow").onclick = () => navigate(pin ? null : current);
  document.addEventListener("keydown", (e) => {
    if (
      e.repeat ||
      e.ctrlKey ||
      e.altKey ||
      e.metaKey ||
      $("devices").open ||
      $("join").open ||
      $("preferences").open ||
      $("overviewEditor").open ||
      $("connectionDialog").open ||
      e.target.matches("select,input")
    )
      return;
    if (e.key.toLowerCase() === "m") toggleWrist();
    else if (/^\d$/.test(e.key) && !$("wrist").open) navigate(Object.keys(views)[Number(e.key) - 1] ?? null);
  });
  $("full").onclick = async () => {
    try {
      if (document.fullscreenElement) await document.exitFullscreen();
      else await document.documentElement.requestFullscreen();
    } catch {
      notice("当前浏览器不支持全屏");
    }
  };
  $("settings").onclick = () => {
    $("result").textContent = "";
    $("preferences").showModal();
  };
  $("close").onclick = () => $("preferences").close();
  const linkDialog = $("connectionDialog");
  let linkInfo = null,
    activePort = null,
    awaitingFirstFrame = false,
    canRemember = false,
    login = "off";
  function loginState(state) {
    login = state;
    const manual = state === "off" || state === "unreadable";
    $("manualLink").hidden = linkDialog.querySelector(".steps").hidden = !manual;
    $("rememberOption").hidden = !canRemember || state !== "off";
    $("rememberLink").checked = false;
    $("savedLink").hidden = state === "off";
    $("savedStatus").textContent = {
      saved: "已记住口令和端口，下次启动时只读连接。忘记口令不会断开当前连接。",
      pending: "收到有效遥测后才会保存口令。",
      unreadable: "已保存的口令不可用，请忘记后重新设置。",
    }[state] || "";
    $("forgetLink").textContent = state === "pending" ? "取消保存" : "忘记口令";
    $("connect").hidden = state === "pending";
    $("armed").closest("label").hidden = state === "pending";
    $("secret").value = "";
  }
  const actionText = {
    readonly: "只读 · 不发送游戏动作",
    locked: "操控锁定 · 等待有效驾驶席",
    loading: "正在核对游戏动作",
    failed: "动作列表读取失败 · 请检查 Actions 开关",
    empty: "当前没有受支持的动作 · 请检查 Actions 开关",
  };
  const reviewedActions = () => actions.filter(({ action_name }) => Object.hasOwn(buttons, action_name));
  function accessLabel() {
    if (source !== "live") return "";
    if (status !== "connected" || !linkInfo) return "操控锁定";
    return linkInfo.action_state === "ready" && armed
      ? `本屏手动授权 · ${reviewedActions().length} 个可用动作`
      : actionText[linkInfo.action_state] || "操控锁定";
  }
  function linkProblem(text = "") {
    $("linkError").hidden = !text;
    $("linkError").textContent = text;
  }
  function describeLink() {
    if (!invoke) return;
    const live = source === "live";
    $("linkButton").textContent = live ? "连接管理" : "连接游戏";
    if (!linkDialog.open) return;
    const title = live ? connection[status] : "未连接游戏";
    if ($("linkState").textContent !== title) $("linkState").textContent = title;
    $("linkState").className = live && status !== "connected" ? "amber" : "";
    $("endpoint").textContent = "127.0.0.1:" + (activePort ?? ($("port").valueAsNumber || 2942));
    $("disconnect").hidden = !live;
    $("connect").textContent = ($("armed").checked ? "手动授权 · " : "只读") + (live ? "重新连接" : "连接游戏");
    const tips = {
      connecting: "正在等待第一帧有效遥测…",
      disconnected: "请确认游戏已启动、Game Telemetry 已开启，且端口与游戏一致。",
      stale: "没有新帧，旧读数已清除。请检查游戏状态和遥测发送间隔。",
      limited: "游戏暂时限频，请勿重复点击连接。",
      unauthenticated: "遥测口令被拒绝，已停止重试。请从游戏重新复制当前口令。",
      incompatible: "服务未返回有效的 v1 遥测，请核对端口、游戏版本和 SDK。",
      lost: "桌面通信异常，已锁定操控。请断开后重新连接。",
      connected:
        session.state.game === 1
          ? "已收到主菜单数据。进入游戏后显示角色，上驾驶席后显示舰船。"
          : session.state.game === 2
            ? "游戏正在加载。"
            : session.state.pilot
              ? "已收到驾驶席数据。"
              : "已收到游戏数据。进入驾驶席后显示飞行仪表。",
    };
    const retry = linkInfo?.retry_ms;
    $("diagnosis").textContent = live
      ? (tips[status] ?? "等待数据") + (retry > 0 ? ` ${Math.ceil(retry / 1000)} 秒后自动重试。` : "")
      : "等待连接。点击连接后才会访问本机游戏。";
    $("linkStats").textContent =
      live && linkInfo
        ? `接收 ${linkInfo.received} 帧　·　${linkInfo.age_ms == null ? "暂无新帧" : `最近一帧 ${linkInfo.age_ms} ms 前`}　·　${accessLabel()}`
        : "";
  }
  function openLink() {
    linkProblem();
    linkDialog.showModal();
    describeLink();
    if (!activePort || status === "unauthenticated") $("secret").focus({ preventScroll: true });
  }
  linkDialog.onclose = () => {
    $("secret").value = "";
    $("armed").checked = false;
    $("rememberLink").checked = false;
    awaitingFirstFrame = false;
  };
  $("layout").value = pref("layout", "standard");
  document.body.dataset.layout = $("layout").value;
  $("layout").onchange = () => {
    document.body.dataset.layout = $("layout").value;
    remember("layout", $("layout").value);
  };
  function speak(text) {
    const api = window.speechSynthesis;
    const voice = api?.getVoices().find((v) => v.localService && /^zh(?:[-_]|$)/i.test(v.lang));
    if (!voice) {
      $("voice").checked = false;
      $("result").textContent = "未找到本地中文语音，保留文字提示。";
      notice("本机未提供中文语音");
      return;
    }
    api.cancel();
    const utterance = new SpeechSynthesisUtterance(text);
    utterance.voice = voice;
    utterance.lang = voice.lang;
    api.speak(utterance);
  }
  let spokenAlarm = null;
  window.speechSynthesis?.getVoices();
  $("voice").onchange = () => {
    spokenAlarm = null;
    if ($("voice").checked) speak("中文告警已开启");
    else window.speechSynthesis?.cancel();
  };
  $("vibrate").disabled = !navigator.vibrate;
  function outputs() {
    const latest = session.log[0]?.id ?? 0;
    // A cleared warning can still be speaking while another alarm remains on screen.
    if (spokenAlarm && !session.alarms.includes(spokenAlarm)) {
      window.speechSynthesis?.cancel();
      spokenAlarm = null;
    }
    if ($("voice").checked && document.visibilityState === "visible") {
      const alarm = session.alarms.find((text) =>
        session.log.some((e) => e.id > voiceId && e.kind === "告警" && e.text === text),
      );
      if (alarm) {
        spokenAlarm = alarm;
        speak(alarm);
      }
    }
    voiceId = latest;
    const f = session.state.feedback,
      level = Math.max(f?.gunfire ?? 0, f?.stick_shaker ?? 0);
    if ($("vibrate").checked && level > 0.15 && previousHaptic <= 0.15 && !document.hidden)
      navigator.vibrate(Math.min(160, Math.round(level * 160)));
    previousHaptic = level;
  }
  const gearText = [null, "收起", "放下中", "已放下", "收起中"];
  const gauges = `<div id="flight" role="group" aria-label="飞行仪表">
    <dl><div class="approachGauge"><dt><b>R-ALT</b> 雷达高度</dt><dd id="radar"></dd></div>
      <div><dt><b>ALT</b> 海拔高度</dt><dd id="altitude"></dd></div></dl>
    <div class="speedBlock">${Hud.speedTape}<div class="figure">
      <small><b>SPD</b> 速度 <span id="speedUnit">m/s</span></small>
      <strong id="velocity"></strong>
      <small id="density"></small><small class="good" hidden id="touchdown">已接地 · 飞行计时停止</small></div></div>
    <dl><div class="approachGauge"><dt><b>V/S</b> 垂直速度</dt><dd id="vertical"></dd></div>
      <div><dt><b>G</b> 实时过载</dt><dd id="loadFactor"></dd></div></dl>
  </div>`;
  const ship = (instruments = "") => `<section class="core" aria-label="战术投影">
    <div id="bearing" aria-label="航向"></div>${instruments}
    <div class="scope">
      <svg viewBox="-200 -200 400 400" aria-hidden="true">
        <g id="arcs" fill="none"></g>
        <path class="shipMark" d="M0-53 9-33 13-8 25 2 28-17 33-8 34 10 43 18 43 28 17 21 13 35 21 43 21 48 0 42 -21 48 -21 43 -13 35 -17 21 -43 28 -43 18 -34 10 -33-8 -28-17 -25 2 -13-8 -9-33Z"/>
      </svg>
      <div id="faces"></div><span id="shipTitle"></span>
    </div>
    <div id="approach" hidden aria-label="进近仪表"></div><div id="health"></div>
    <button id="projectionToggle" hidden></button></section>`;
  let inspectShields = false;
  const powerMap = `<section class="schematic"><div id="busHeader"></div><div class="projection">${Hud.blueprint()}</div><div id="systemDetail"></div></section>`;
  let selectedSystem = "powerplants";
  const phases = [null, "已关闭", "待机", "启动与校准", "航行中", "冷却"];
  const mission = panel("当前追踪任务", "contract");
  const locationFocus = `<section class="navFocus"><h2>位置层级 · 非实时星图</h2>
    ${Hud.globe.replaceAll("azimuth", "navAzimuth")}<div id="location"></div></section>`;
  const transit = `<section class="navFocus" aria-label="量子航程">
    ${$("transit").innerHTML}<div id="route"><div id="endpoints" class="endpoints"></div><div id="arrival"></div></div></section>`;
  const combat = panel("武器编组", "weapons");
  const defence = panel("自卫系统", "defence");
  const activity = panel("战斗时间轴", "events");
  // These field IDs are display preferences, never SDK commands or live telemetry values.
  const defaultSlots = ["gear", "doors", "lock", "lights", "cruise", "coupled", "night", "gsafe"];
  const fieldLabels = {
    gear: "起落架",
    doors: "舱门",
    lock: "门锁",
    lights: "外部灯光",
    cruise: "巡航",
    coupled: "耦合",
    night: "夜视",
    gsafe: "过载保护",
    limit: "速度限制",
    ...powerNames,
    decoy: "诱饵弹",
    noise: "噪声场",
  };
  function validSlots(slots) {
    if (!Array.isArray(slots) || slots.length !== defaultSlots.length) return false;
    const chosen = slots.filter((id) => id !== "");
    return (
      chosen.length > 0 &&
      new Set(chosen).size === chosen.length &&
      chosen.every((id) => typeof id === "string" && Object.hasOwn(fieldLabels, id))
    );
  }
  // Keep 2.1.4 deck preferences, ignoring the retired mission layout.
  const overviewKey = "overview.v1";
  const storedDeck = pref(overviewKey, {}).deck;
  let deckSlots = validSlots(storedDeck) ? storedDeck : defaultSlots;
  const editor = $("overviewEditor");
  let draft = [];
  function showSlots(slots) {
    draft = slots.slice();
    $("deckSlots")
      .querySelectorAll("select")
      .forEach((select, index) => {
        select.value = draft[index];
        select.closest("label").classList.toggle("omitted", !select.value);
      });
    const count = draft.filter(Boolean).length;
    $("saveOverview").disabled = !count;
    text("slotStatus", count ? `状态栏 ${count}/8` : "至少保留一项");
  }
  defaultSlots.forEach((_, i) => {
    const title = `0${i + 1}`;
    const label = document.createElement("label");
    const select = document.createElement("select");
    select.id = `slot-deck-${i}`;
    select.setAttribute("aria-label", `状态栏 ${title}`);
    select.add(new Option("不显示", ""));
    for (const [key, name] of Object.entries(fieldLabels)) select.add(new Option(name, key));
    select.onchange = () => {
      const other = draft.indexOf(select.value);
      if (select.value && other !== -1) draft[other] = draft[i];
      draft[i] = select.value;
      showSlots(draft);
    };
    label.append(title, select);
    $("deckSlots").append(label);
  });
  function customize() {
    showSlots(deckSlots);
    editor.showModal();
    $("slot-deck-0").focus();
  }
  $("customizeFlight").onclick = () => {
    $("preferences").close();
    customize();
  };
  $("resetDeck").onclick = () => showSlots(defaultSlots);
  $("cancelOverview").onclick = () => editor.close();
  $("saveOverview").onclick = () => {
    if (!validSlots(draft)) return;
    deckSlots = draft.slice();
    editor.close();
    remember(overviewKey, { deck: deckSlots });
    render();
  };
  const customButton = `<button class="customize" data-custom="deck" aria-haspopup="dialog" aria-label="自定义操控台状态栏" title="自定义操控台状态栏">${icon("settings")}</button>`;
  // Keep navigation controls mounted when only telemetry changes, including keyboard focus.
  const stationCodes = { engineering: "PWR", life: "VITAL", combat: "DEF", quantum: "QD", mission: "MSN", perf: "PERF" };
  const brief = (key) => `<section class="brief ${key}Brief">
    <h2><button data-open="${key}" aria-label="打开${views[key]}"><b>${stationCodes[key]}</b>${views[key]}
      <small id="tag-${key}"></small><span aria-hidden="true">›</span></button></h2>
    <div id="brief-${key}"></div></section>`;
  const deckLink =
    source === "mirror"
      ? `<div class="consoleLink">飞控状态<small>只读副屏</small></div>`
      : `<button class="consoleLink" data-open="deck" aria-label="打开操控台">操控台 ›<small id="tag-deck"></small></button>`;
  const layouts = {
    flight:
      `<div class="rail portRail">
      <section class="brief fuelBrief"><h2><b>FUEL</b>燃料与加力</h2><div id="fuel"></div></section>
      ${brief("engineering")}
      <section class="brief personBrief"><h2><b>PILOT</b>角色与环境</h2><div id="brief-person"></div></section>
      ${brief("life")}</div>` +
      ship(gauges) +
      `<div class="rail starboardRail">${brief("combat")}${brief("quantum")}${brief("mission")}${brief("perf")}</div>
       <div class="quick wide" id="switches">${deckLink}<div id="switchStates"></div>${customButton}</div>`,
    combat: stack(defence, combat) + ship() + stack(panel("舰体变化 · %", "trend"), activity),
    engineering:
      panel("系统供电", "supply") +
      powerMap +
      panel("告警指示灯", "lights") +
      panel("六轴反馈 · 阻力 / 阻尼", "axes", "wide"),
    quantum: stack(panel("量子引擎", "progress"), panel("航段信息", "leg")) + transit + mission,
    mission: mission + locationFocus + panel("角色与经济", "actor"),
    life:
      stack(panel("生命体征", "vitals"), panel("角色信息", "actor")) +
      stack(panel("心率 · BPM", "trend"), mission) +
      panel("周围环境", "environment"),
    deck: `<section class="panel wide"><div class="line"><h2>虚拟操控台</h2><button id="edit">调整顺序</button></div><p id="deckHint"></p><div id="keys"></div></section>`,
    perf:
      panel("客户端 · 帧耗时", "runtime") +
      panel("服务器与分片", "server") +
      panel("网络链路", "net") +
      panel("数据源", "diagnostic", "wide"),
    log:
      `<section class="panel wide line"><h2>航行记录</h2><select id="records" aria-label="回放记录"><option value="">本次会话</option></select><button id="incident" hidden>查看事故片段</button><button id="freeze">冻结回放</button></section>` +
      panel("航程统计 · 应用估算", "stats") +
      `<section class="panel"><h2>飞行回放 · 速度 m/s</h2><div id="trend"></div><input type="range" id="cursor" min="0" value="0" aria-label="回放时间"><div id="point"></div></section>` +
      panel("事件日志", "events"),
  };
  function revealStation() {
    // The selected key may be outside the bottom strip after rotating a tablet or phone.
    const active = nav.querySelector("[aria-current]");
    if (active && nav.scrollWidth > nav.clientWidth)
      nav.scrollLeft = active.offsetLeft - nav.offsetLeft + (active.clientWidth - nav.clientWidth) / 2;
  }
  window.addEventListener("resize", revealStation);
  function station(name) {
    if (name === current) return;
    current = name;
    editing = false;
    first = null;
    replay = null;
    text("stationName", views[name]);
    $("station").className = name;
    $("station").innerHTML = layouts[name];
    for (const btn of nav.children) {
      if (btn.dataset.view === name) btn.setAttribute("aria-current", "page");
      else btn.removeAttribute("aria-current");
    }
    revealStation();
    if (!$("wrist").open) window.scrollTo(0, 0);
    if (name === "engineering") {
      $("supply").innerHTML = Object.entries(powerNames)
        .map(
          ([key, label], i) =>
            `<button data-system="${key}"><span class="index">0${i + 1}</span>${icon(key)}<b>${label}</b><small></small></button>`,
        )
        .join("");
      $("supply").onclick = (e) => {
        const key = e.target.closest("button")?.dataset.system;
        if (!key) return;
        selectedSystem = key;
        engineering(session.state);
      };
    }
    stopMotion();
    if (name === "flight" || name === "combat") put("bearing", Hud.compass);
    if (name === "flight") {
      inspectShields = false;
      $("projectionToggle").onclick = () => {
        inspectShields = !inspectShields;
        vessel(session.state);
        paintGauges(session.state);
      };
    }
    if (name === "log") setupReplay();
    if (name === "deck")
      $("edit").onclick = () => {
        editing = !editing;
        first = null;
        render();
      };
  }
  function landingDisplay(s) {
    const condition =
      s.landed === true
        ? "已接地"
        : s.landed == null
          ? "接地状态未知"
          : s.sinkWarning
            ? "下降过快"
            : s.vertical == null
              ? "垂速未知"
              : s.vertical < -0.05
                ? "↓ 下降"
                : s.vertical > 0.05
                  ? "↑ 爬升"
                  : "垂速近零";
    const radar = s.radar != null && s.radar >= 0 ? s.radar : null;
    const danger = s.sinkWarning ? "danger" : "";
    // Rebuild the projection only for a discrete change (including loss of the altitude reference).
    const key = [s.gear, danger, condition, radar == null, radar > 50].join(":");
    if ($("approach").mode === key) return;
    $("approach").mode = key;
    put(
      "approach",
      `<div class="landingReadouts">
      <div><small>雷达高度　RAD ALT</small><strong id="landingRadar"></strong>${radar == null ? "" : " <span>m</span>"}</div>
      <div class="${danger}"><small>垂直速度　V/S</small><strong id="landingVertical"></strong> <span>m/s</span></div>
    </div><div class="landingScene">${Hud.approach(radar, s.gear, s.sinkWarning)}</div>
    <div class="landingState ${danger}"><b>${icon("gear")}起落架 · ${gearText[s.gear] ?? "—"}</b><span>LANDING</span><strong>${condition}</strong></div>`,
    );
  }
  function vessel(s) {
    const showLanding = current === "flight" && s.approach;
    if (!showLanding) inspectShields = false;
    $("projectionToggle").hidden = !showLanding;
    $("projectionToggle").textContent = inspectShields ? "返回进近" : "查看护盾";
    const projected = showLanding && !inspectShields;
    $("approach").hidden = !projected;
    $("faces").parentElement.hidden = projected;
    if (projected) landingDisplay(s);
    else if ($("approach").mode) {
      $("approach").mode = null;
      put("approach", "");
    }
    text(
      "shipTitle",
      s.ship
        ? `${s.seat || "座位未知"} · ${{ 1: "全向盾", 2: "双面盾", 4: "四面盾" }[s.faces.length] || "护盾未知"}`
        : "无可用舰船数据",
    );
    const n = s.faces.length;
    const angles = n === 4 ? [-90, 90, 180, 0] : [-90, 90];
    const polar = (a) => [161 * Math.cos((a * Math.PI) / 180), 161 * Math.sin((a * Math.PI) / 180)].join(" ");
    put(
      "arcs",
      s.faces
        .map(({ value: v, low }, j) => {
          const half = 180 / n - 3,
            a = angles[j] - half,
            b = angles[j] + half;
          const path = `M${polar(a)} A161 161 0 ${n === 1 ? 1 : 0} 1 ${polar(b)}`;
          // The whole sector stays marked on a low face, including when its fill reaches zero.
          return `<g class="shieldArc ${low ? "danger" : ""}">
            <path class="shieldTrack" d="${path}"/>
            ${v == null ? "" : `<path d="${path}" pathLength="100" stroke-dasharray="${v} 100"/>`}
          </g>`;
        })
        .join(""),
    );
    put(
      "faces",
      s.faces
        .map(
          ({ name, value: v, low }, j) =>
            `<span class="face f${j} ${low ? "danger" : ""}">${low ? "! " : ""}${name}盾 <b>${pct(v)}</b></span>`,
        )
        .join(""),
    );
    put("health", meter("舰体完整度", s.hull) + meter("护盾总量", s.shield));
  }
  // One presentation-only tween. Raw Session frames still drive alarms, logs, controls and mirrors.
  const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
  let target = null,
    origin = null,
    startAt = 0,
    span = 0,
    animation = 0,
    nextPaint = 0;
  function stopMotion() {
    if (animation) cancelAnimationFrame(animation);
    animation = 0;
    origin = null;
    target = null;
    nextPaint = 0;
  }
  function paintGauges(v) {
    Hud.moveTape($("headingTicks"), v.heading, true);
    text("degrees", v.heading == null ? "—" : String(Math.round(v.heading) % 360).padStart(3, "0") + "°");
    if (current !== "flight") return;
    // Keep the tape and readout in the same unit at quantum speeds. Raw samples remain in m/s.
    const scale = v.speed >= 1e6 ? 1e6 : v.speed >= 1e4 ? 1e3 : 1;
    const speed = v.speed == null ? null : v.speed / scale;
    Hud.moveTape($("speedTicks"), speed, false);
    text("velocity", fmt(speed, "", scale > 1 && speed < 100 ? 1 : 0));
    text("speedUnit", scale === 1e6 ? "Mm/s" : scale === 1e3 ? "km/s" : "m/s");
    text("radar", fmt(v.radar, " m", session.state.approach ? 1 : 0));
    text("altitude", fmt(v.altitude, " m"));
    text("vertical", fmt(v.vertical, " m/s", 1));
    text("loadFactor", fmt(v.g, " G", 1));
    if ($("approach").hidden) return;
    const height = v.radar != null && v.radar >= 0 ? v.radar : null;
    text("landingRadar", fmt(height, "", 1));
    text("landingVertical", fmt(v.vertical, "", 1));
    if (height != null && $("altMark")) {
      const y = 236 - 2.4 * Math.min(50, height);
      const shuttle = $("shuttle");
      if (shuttle.heightMark !== y) {
        shuttle.heightMark = y;
        shuttle.setAttribute("transform", `translate(0 ${y})`);
        $("dropLines").setAttribute("d", `M-96 ${y}V236M96 ${y}V236`);
        $("altMark").setAttribute("d", `M-235 ${y}h32m406 0h32`);
      }
    }
  }
  function animate(now) {
    animation = 0;
    const fraction = (now - startAt) / span;
    if (fraction >= 1) {
      paintGauges(target);
      return;
    }
    if (now >= nextPaint - 1) {
      paintGauges(interpolate(origin, target, fraction));
      nextPaint += 1000 / 60;
      if (nextPaint <= now) nextPaint = now + 1000 / 60;
    }
    animation = requestAnimationFrame(animate);
  }
  function present(s, reset = false) {
    if (current !== "flight" && current !== "combat") return;
    if (document.hidden || $("wrist").open || linkDialog.open || $("preferences").open || editor.open) {
      stopMotion();
      if (reset || status !== "connected" || !s.key) paintGauges(s);
      return;
    }
    const now = performance.now();
    const dt = target ? s.time - target.time : 0;
    const gapLimit = source === "mirror" ? 300 : 180;
    const continuous =
      !reset &&
      status === "connected" &&
      !reducedMotion.matches &&
      target?.key &&
      s.key === target.key &&
      s.seat === target.seat &&
      s.role === target.role &&
      s.mode === target.mode &&
      s.landed === target.landed &&
      s.approach === target.approach &&
      s.gear === target.gear &&
      !s.sinkWarning &&
      !s.down &&
      now - startAt < gapLimit &&
      dt >= 0 &&
      dt <= gapLimit &&
      Hud.instruments.every((k) => Number.isFinite(target[k]) === Number.isFinite(s[k]));
    if (current === "flight" && !$("approach").hidden) landingDisplay(s);
    if (continuous && !dt && animation) return;
    if (!continuous || !dt || !Hud.instruments.some((k) => s[k] !== target[k])) {
      stopMotion();
      target = s;
      startAt = now;
      paintGauges(s);
      return;
    }
    origin = animation ? interpolate(origin, target, (now - startAt) / span) : target;
    target = s;
    startAt = now;
    span = Math.max(35, Math.min(dt + 8, source === "mirror" ? 145 : 75));
    if (!animation) animation = requestAnimationFrame(animate);
  }
  document.addEventListener("visibilitychange", () => present(session.state, true));
  for (const dialog of [linkDialog, $("preferences"), $("wrist"), editor]) {
    dialog.addEventListener("close", () => present(session.state, true));
  }
  const trio = (items) =>
    `<div class="trio">${items
      .map(
        ([label, reading, warn]) =>
          `<div class="${warn ? "danger" : ""}"><small>${warn ? "! " : ""}${label}</small><strong>${esc(reading)}</strong></div>`,
      )
      .join("")}</div>`;
  const circuitLabels = {
    gravity_generators: "重力",
    shield_generators: "护盾发生",
    shield_emitters: "护盾发射",
  };
  function powerSummary(s) {
    const keys = Object.keys(powerNames);
    const known = keys.filter((k) => typeof s.power[k] === "boolean");
    const powered = known.filter((k) => s.power[k]).length;
    return { keys, known: known.length, powered };
  }
  function systemsBrief(s) {
    const { keys, known, powered } = powerSummary(s);
    text(
      "tag-engineering",
      known === keys.length ? `供电 ${powered} / ${known}` : `未知 ${keys.length - known} 项`,
    );
    put(
      "brief-engineering",
      keys
        .map((key) => {
          const on = s.power[key];
          const state = on == null ? "unknown" : on ? "on" : "off";
          const label = `${powerNames[key]} · ${yes(on, "已供电", "未供电")}`;
          return `<span role="img" data-power="${key}" data-state="${state}" title="${label}" aria-label="${label}"><b>${yes(on, "✓", "!")}</b>${circuitLabels[key] ?? powerNames[key]}</span>`;
        })
        .join(""),
    );

    text("tag-combat", s.preset || "编组 —");
    const threats = [
      ["导弹", s.missile, "导弹来袭"],
      ["受击", s.hit, "舰体受击"],
      ["接近", s.prox, "接近警告"],
    ];
    const ready =
      s.weapons.length && s.weapons.every((w) => typeof w.ready_to_fire === "boolean")
        ? `${s.weapons.filter((w) => w.ready_to_fire).length} / ${s.weapons.length}`
        : null;
    put(
      "brief-combat",
      `<div class="threats">${threats
        .map(
          ([name, active, warning]) =>
            `<span class="${active ? "danger" : active === false ? "clear" : ""}">${active ? `! ${warning}` : `${name} ${active === false ? "无警报" : "—"}`}</span>`,
        )
        .join("")}</div>` +
        trio([
          ["可开火", ready],
          ["诱饵弹", fmt(s.decoy), s.decoy != null && s.decoy <= 5],
          ["噪声场", fmt(s.noise)],
        ]),
    );

    const d = s.debug;
    text("tag-perf", d ? `丢包 ${fmt(d.network?.packet_loss_percent, "%", 2)}` : "无调试数据");
    put(
      "brief-perf",
      trio([
        ["客户端 FPS", fmt(d?.fps, "", 1)],
        ["服务器 FPS", fmt(d?.server?.fps, "", 1)],
        ["延迟 ms", fmt(d?.network?.ping_ms)],
      ]),
    );
    put(
      "brief-person",
      rows([
        ["饱食度", pct(s.food)],
        ["水分", pct(s.water)],
        ["犯罪等级", s.crime],
        ["禁火区", yes(s.safe, "是", "否")],
        ["环境辐射率", fmt(s.radiation, "", 3)],
        ["余额", balance(s.uec)],
      ]),
    );
    text("tag-life", `体温 ${fmt(s.temperature, " °C", 1)}`);
    put(
      "brief-life",
      trio([
        ["生命值", pct(s.health), s.health != null && s.health < 25],
        ["血氧", pct(s.oxygen), s.oxygen != null && s.oxygen < 25],
        ["心率 BPM", fmt(s.heart)],
      ]),
    );
  }
  function contractHint(s) {
    if (s.revision != null) return "正在同步任务详情…";
    // LAN frames carry the task details but not the SDK revision.
    if (remote || s.movement == null) return "暂无追踪任务详情";
    return "当前未追踪任务";
  }
  function routeBrief(s) {
    text("tag-quantum", phases[s.phase] ?? "状态未知");
    const destination = s.destination || "目的地 —";
    const detail =
      s.phase === 4
        ? [
            ["剩余", s.remaining == null ? "—" : fmt(s.remaining / 1000, " km")],
            ["抵达倒计时", clock(s.eta)],
          ]
        : [
            ["引擎启动", pct(s.spool)],
            ["目标校准", pct(s.calibration)],
          ];
    put(
      "brief-quantum",
      `<div class="flightRoute"><b>${esc(s.path.at(-1))}</b><span aria-hidden="true">⟶</span><b>${esc(destination)}</b></div>` +
        `<div class="routeDetail">${detail.map(([name, reading]) => `<span>${name} <b>${reading}</b></span>`).join("")}</div>`,
    );
    const c = s.contract;
    const progress =
      c?.objectives_total > 0 && c.objectives_completed != null
        ? `${c.objectives_completed} / ${c.objectives_total}`
        : "—";
    const left =
      c?.ends_at_unix_ms != null && s.time != null ? Math.max(0, (c.ends_at_unix_ms - s.time) / 1000) : null;
    text("tag-mission", c ? `目标 ${progress}` : "");
    const title = esc(c?.title);
    const objective = esc(c?.current_objective?.text);
    put(
      "brief-mission",
      c
        ? `<b title="${title}">${title}</b><span title="${objective}">${objective}</span><small>距截止 ${clock(left)}</small>`
        : `<span>${contractHint(s)}</span>`,
    );
  }
  // All three resources have a measured ratio. Leave the scale blank for an absent reading.
  function fuelDial(label, value) {
    const reading = Number.isFinite(value) && value >= 0 && value <= 100 ? value : null;
    const arc = 'd="M15.36 70 A40 40 0 1 1 84.64 70" pathLength="100"';
    return `<div class="fuelDial" title="${label} ${pct(reading)}">
      <svg viewBox="0 0 100 78" aria-hidden="true" fill="none" stroke-width="11">
        ${reading == null ? "" : `<path ${arc} stroke="var(--track)"/>
          <path ${arc} stroke="var(--series)" stroke-dasharray="${reading} 100"/>
          <path ${arc} stroke="var(--glass)" stroke-dasharray="1 9" stroke-dashoffset=".5" stroke-width="13"/>`}
      </svg><b>${pct(reading)}</b><small>${label}</small></div>`;
  }
  function instruments(s) {
    systemsBrief(s);
    routeBrief(s);
    text("density", `大气 ${fmt(s.density, " kg/m³", 2)}`);
    $("touchdown").hidden = !(s.approach && s.landed === true);
    $("density").hidden = !$("touchdown").hidden;
    put(
      "fuel",
      fuelDial("氢燃料", s.hydrogen) +
        fuelDial("量子燃料", s.quantum) +
        fuelDial("加力储备", s.boost) +
        `<small class="line">氢续航 · 估算 <b>${clock(s.endurance)}</b></small>`,
    );
    if (source !== "mirror") {
      const manual = armed && s.pilot && status === "connected" && linkInfo?.action_state === "ready";
      text(
        "tag-deck",
        manual ? `手动 · ${reviewedActions().length} 项` : status === "connected" && !armed ? "只读" : "已锁定",
      );
    }
    const visible = deckSlots.filter(Boolean);
    const strip = $("switchStates");
    if (strip.childElementCount !== visible.length) strip.style.setProperty("--count", visible.length);
    put(
      "switchStates",
      visible
        .map((key) => {
          const power = Object.hasOwn(powerNames, key);
          const value = power ? s.power[key] : s.switches[key];
          let reading = power ? yes(value, "已供电", "未供电") : yes(value);
          if (key === "gear") reading = gearText[s.gear] ?? "—";
          if (key === "lock") reading = yes(value, "已锁", "解锁");
          if (key === "decoy" || key === "noise") reading = fmt(s[key]);
          const label = circuitLabels[key] ?? fieldLabels[key];
          return `<div data-field="${key}" data-active="${value === true}" title="${fieldLabels[key]}">${icon(key)}<small>${label}</small><b>${reading}</b></div>`;
        })
        .join(""),
    );
  }
  function defense(s) {
    put(
      "defence",
      `<div class="warning ${s.missile ? "danger" : ""}">${icon("combat")}${s.missile == null ? "导弹指示未知" : yes(s.missile, "导弹来袭", "未报告导弹来袭")}</div>` +
        rows([
          ["受击指示", yes(s.hit, "受击", "正常")],
          ["接近指示", yes(s.prox, "接近", "正常")],
          ["护盾变化 · 估算", fmt(s.recovery, " 个百分点/s", 1)],
        ]) +
        `<div class="stores">${["decoy", "noise"]
          .map(
            (k) =>
              `<div>${icon(k)}<small>${k === "decoy" ? "诱饵弹" : "噪声场"}</small><strong>${fmt(s[k])}</strong></div>`,
          )
          .join("")}</div>`,
    );
    put(
      "weapons",
      `<div class="line"><b>${esc(s.preset)}</b><small>${s.turret ? "炮塔夜视 " + yes(s.turretNight) : "当前预设"}</small></div>` +
        (s.weapons.length
          ? s.weapons
              .map(
                (w) =>
                  `<div class="weapon" data-ready="${w.ready_to_fire === true}">${icon("weapons")}<b>${esc(w.name)}</b><small>${yes(w.is_powered, "供电", "断电")} · ${yes(w.ready_to_fire, "可开火", "不可开火")} · ${yes(w.contained_in_preset, "组内", "组外")}</small></div>`,
              )
              .join("")
          : "<p>此座位没有武器数据</p>"),
    );
  }
  function engineering(s) {
    const { keys, known, powered } = powerSummary(s);
    const selected = s.power[selectedSystem];
    for (const button of $("supply").children) {
      const k = button.dataset.system,
        powered = s.power[k];
      button.setAttribute("aria-pressed", String(k === selectedSystem));
      button.dataset.state = powered == null ? "unknown" : powered ? "on" : "off";
      button.querySelector("small").textContent = yes(powered, "已供电", "未供电");
    }
    put(
      "busHeader",
      `<div><small>舰船工程　/　SYSTEMS</small><strong>${esc(s.ship)}</strong></div><div><small>已供电 / 已知</small><strong>${known ? `${powered} / ${known}` : "—"}</strong></div>`,
    );
    put("busMap", Hud.nodes(s.power, selectedSystem));
    put(
      "systemDetail",
      `<div class="line">${icon(selectedSystem)}<b>0${keys.indexOf(selectedSystem) + 1}　${powerNames[selectedSystem]}</b><span class="${selected === false ? "danger" : ""}">${yes(selected, "已供电", "未供电")}</span></div><small>供电示意　/　不代表组件实位或健康度</small>`,
    );
    put(
      "lights",
      Object.entries(signals)
        .map(([k, label]) => {
          const v = s.indicators[k];
          return `<div class="annunciator ${v === 1 ? "good" : v >= 3 && v <= 6 ? "danger" : ""}"><span>${k.toUpperCase()}</span><b>${label}</b><small>${esc(states[v])}</small></div>`;
        })
        .join(""),
    );
    const f = s.feedback;
    put(
      "axes",
      [
        ...["angular", "linear"].flatMap((group, i) =>
          ["x", "y", "z"].map((axis, j) => {
            const a = f?.[group]?.[axis];
            return [
              ["俯仰", "横滚", "偏航", "横移", "纵移", "垂直"][i * 3 + j],
              `${fmt(a?.resistance, "", 2)} / ${fmt(a?.damping, "", 2)}`,
            ];
          }),
        ),
        ["开火", pctOf(f?.gunfire)],
        ["失速振动", pctOf(f?.stick_shaker)],
      ]
        .map(([k, v]) => `<div><small>${k}</small><b>${v}</b></div>`)
        .join(""),
    );
  }
  const pctNumber = (amount, total) =>
    Number.isFinite(amount) && total > 0 ? Math.min(100, (100 * amount) / total) : null;
  const pctOf = (x) => (Number.isFinite(x) ? pct(x * 100) : "—");
  function navigation(s) {
    const c = s.contract;
    const details = c
      ? `<h3>${esc(c.title)}</h3><p>${esc(c.current_objective?.text)}</p>` +
        (current !== "life" && c.objectives_total > 0
          ? meter("可见目标进度", pctNumber(c.objectives_completed, c.objectives_total))
          : "") +
        rows([
          ["委托人", c.giver_name],
          ["可见目标", `${c.objectives_completed} / ${c.objectives_total}`],
          ["距截止", c.ends_at_unix_ms == null ? "—" : clock(Math.max(0, (c.ends_at_unix_ms - s.time) / 1000))],
        ])
      : `<p>${contractHint(s)}</p>`;
    const scope = current === "mission"
      ? `<small>游戏遥测仅提供当前追踪任务。请在游戏内查看全部已接任务，切换追踪后这里会自动同步。</small>`
      : "";
    put("contract", details + scope);
    put(
      "location",
      `<h3>${esc(s.path.join("　/　"))}</h3>` +
        rows([
          ["当前管辖", s.jurisdiction],
          ["禁火区", yes(s.safe, "是", "否")],
          ["犯罪等级", s.crime],
        ]),
    );
    put(
      "actor",
      (current === "mission"
        ? Hud.helmet
        : rows([["犯罪等级", s.crime], ["禁火区", yes(s.safe, "是", "否")]], "law")) +
        rows([
          ["身份", s.player],
          ["移动状态", [null, "步行", "舱外活动", "就座"][s.movement]],
          ["座位", s.seat],
          ["职责", [null, "驾驶员", "炮手", "船员"][s.role]],
          ["余额", balance(s.uec)],
        ]),
    );
    put(
      "progress",
      `<h3>${phases[s.phase] ?? "状态未知"}</h3>` +
        meter("引擎启动", s.spool) +
        meter("目标校准", s.calibration),
    );
    // Keep long, scrollable names mounted while the time and distance count down.
    $("endpoints")?.classList.toggle("untargeted", !s.destination);
    put(
      "endpoints",
      `<div><small>当前位置</small><b>${esc(s.path.at(-1))}</b></div>
       <div><small>目的地</small><b>${esc(s.destination)}</b></div>`,
    );
    put(
      "arrival",
      value("抵达倒计时", clock(s.eta)) +
        rows([
          ["剩余距离", s.remaining == null ? null : fmt(s.remaining / 1000, " km")],
          ["预计抵达 · 本地", s.eta == null ? null : local(s.time + s.eta * 1000)],
        ]),
    );
    put(
      "leg",
      rows([
        ["量子燃料", pct(s.quantum)],
        ["本段消耗 · 估算", fmt(session.trip, " 个百分点", 2)],
        ["管辖区域", s.jurisdiction],
      ]),
    );
  }
  function life(s) {
    put(
      "vitals",
      meter("生命值", s.health) +
        meter("血氧", s.oxygen) +
        meter("饱食度", s.food) +
        meter("水分", s.water) +
        rows([
          ["核心体温", fmt(s.temperature, " °C", 1)],
          ["中毒等级", s.intoxication],
        ]),
    );
    put(
      "environment",
      Hud.helmet +
        `<div class="readouts">${value("外部温度 · °C", fmt(s.external, "", 1))}${value("环境辐射率 · 原值", fmt(s.radiation, "", 3))}</div>` +
        rows([
          ["大气", yes(s.breathable, "可呼吸", "不可呼吸")],
          ["重力", fmt(s.gravity, " G", 2)],
          ["气压", fmt(s.pressure, " atm", 2)],
        ]),
    );
  }
  function perf(s) {
    const d = s.debug,
      n = d?.network,
      ms = (v) => fmt(v, " ms", 1);
    put(
      "runtime",
      value("客户端", fmt(d?.fps, "", 1), "FPS") +
        rows([
          ["帧时间", ms(d?.frame_time_ms)],
          ["主线程", ms(d?.main_thread_ms)],
          ["渲染线程", ms(d?.render_thread_ms)],
          ["GPU", ms(d?.gpu_ms)],
          ["显存占用", fmt(d?.vram?.used_mb, " MiB")],
          ["显存预算", fmt(d?.vram?.budget_mb, " MiB")],
        ]),
    );
    put(
      "server",
      value("服务器", fmt(d?.server?.fps, "", 1), "FPS") +
        rows([
          ["卡顿次数", d?.server?.hitch_count],
          ["分片", d?.shard_name || d?.shard_id],
          ["游戏场景", [null, "主菜单", "加载中", "游戏中"][s.game]],
        ]),
    );
    put(
      "net",
      value("网络延迟", fmt(n?.ping_ms), "ms") +
        rows([
          ["丢包率", fmt(n?.packet_loss_percent, "%", 2)],
          ["上行", fmt(n?.bits_per_second_out, " bit/s")],
          ["下行", fmt(n?.bits_per_second_in, " bit/s")],
        ]),
    );
    put(
      "diagnostic",
      `<p>${esc(connection[status])} · ${d ? "Debug 约每秒更新，未返回的字段显示 —" : "无调试数据。游戏中需另行开启 Game Telemetry Debug Info。"}</p>`,
    );
  }
  function can(name, hold = 0) {
    const s = session.state,
      k = buttons[name]?.[1];
    return (
      !pending &&
      !swapping &&
      !editing &&
      armed &&
      source === "live" &&
      status === "connected" &&
      Object.hasOwn(buttons, name) &&
      performance.now() >= nextReady &&
      allowed(s, actions, name, hold) &&
      !s.disabled[k]
    );
  }
  function ordering() {
    return "order." + (session.state.key || "none");
  }
  function order() {
    return arrange(
      reviewedActions().map((a) => a.action_name),
      pref(ordering(), []),
    );
  }
  function deck(s) {
    const names = order();
    $("edit").disabled = !names.length || !s.key;
    $("edit").textContent = editing ? "结束调整" : "调整顺序";
    $("deckHint").textContent = editing
      ? "点选两个按键交换位置，不会发送动作。"
      : source === "mirror"
        ? "只读副屏 · 不转发游戏动作"
        : source === "idle"
          ? "未连接游戏 · 操控已锁定"
          : !armed || !s.pilot
            ? accessLabel()
            : "仅显示服务端列出的已核对动作。每次点击仅请求一次。";
    put(
      "keys",
      names
        .map((name) => {
          const [label, k] = buttons[name];
          const v = s.switches[k] ?? s.power[k];
          const hold = actions.find((a) => a.action_name === name).holdable;
          // Lock/unlock are distinct commands sharing one feedback field, not two toggles.
          const toggle = k !== "ping" && k !== "lock";
          let feedback = yes(v);
          if (k === "gear") feedback = gearText[s.gear] ?? "—";
          if (k === "lock") feedback = yes(v, "当前已锁", "当前已解锁");
          if (k === "ping") feedback = "单次";
          const light = toggle && typeof v === "boolean" ? `<i class="indicator" aria-hidden="true"></i>` : "";
          return `<div class="key" data-active="${toggle && v === true}">
            <button data-action="${esc(name)}" ${!editing && !can(name) ? "disabled" : ""} class="${first === name ? "picked" : ""}">
              ${icon(name === "v_unlock_all_doors" ? "unlock" : k)}<b>${esc(label)}</b><small>${light}${feedback}</small>
            </button>
            ${!editing && hold ? `<button data-action="${esc(name)}" data-hold="800" ${can(name, 800) ? "" : "disabled"}>保持 0.8 秒</button>` : ""}
          </div>`;
        })
        .join("") || "<p>无可用动作</p>",
    );
  }
  $("station").addEventListener("click", async (e) => {
    const custom = e.target.closest("button[data-custom]");
    if (custom) return customize();
    const go = e.target.closest("button[data-open]");
    if (go) return navigate(go.dataset.open);
    const btn = e.target.closest("button[data-action]");
    if (!btn || !e.isTrusted || btn.disabled) return;
    const name = btn.dataset.action,
      hold = Number(btn.dataset.hold || 0);
    if (editing) {
      if (!first) first = name;
      else {
        const list = order(),
          a = list.indexOf(first),
          b = list.indexOf(name);
        if (a >= 0 && b >= 0) {
          [list[a], list[b]] = [list[b], list[a]];
          remember(ordering(), list);
        }
        first = null;
      }
      deck(session.state);
      return;
    }
    if (!can(name, hold)) return;
    pending = true;
    const target = session;
    nextReady = performance.now() + Math.max(hold, 200);
    try {
      const status = await invoke("trigger", { name, hold, epoch });
      if (session !== target) return;
      const result = statuses[status] || "未知回执";
      session.record("操控", buttons[name][0] + " · " + result);
      notice(result);
    } catch (err) {
      notice(String(err));
      if (target === session) session.record("操控", "请求失败 · 不自动重试");
    } finally {
      pending = false;
      render();
    }
  });
  $("station").addEventListener("keydown", (e) => {
    if (e.repeat && (e.key === "Enter" || e.key === " ")) e.preventDefault();
  });
  function chart(data, key) {
    const valid = data.filter((p) => Number.isFinite(p[key]));
    if (!valid.length) {
      put("trend", "<p>暂无可用采样</p>");
      return;
    }
    const max = Math.max(1, ...valid.map((p) => p[key])),
      min = Math.min(...valid.map((p) => p[key]));
    const lower = Math.max(0, Math.floor(min - 0.1 * (max - min)) - 1),
      upper = Math.ceil(max) + 1;
    const start = data[0].time,
      span = Math.max(1, data.at(-1).time - start);
    const x = (p) => 38 + (300 * (p.time - start)) / span,
      y = (p) => 119 - (105 * (p[key] - lower)) / (upper - lower);
    let path = "",
      gap = true;
    for (const p of data) {
      if (!Number.isFinite(p[key])) {
        gap = true;
        continue;
      }
      path += (gap || (key === "heart" ? p.heartBreak : p.break) ? "M" : "L") + x(p) + " " + y(p) + " ";
      gap = false;
    }
    const open = $("trend").querySelector("details")?.open;
    const latest = valid.at(-1);
    put(
      "trend",
      `<svg class="plot" viewBox="0 0 350 155" role="img" aria-label="历史采样，数值见下表"><path stroke="#304659" d="M38 14H338M38 67H338M38 119H338"/><g fill="currentColor"><text y="18">${fmt(upper)}</text><text y="123">${fmt(lower)}</text><text x="38" y="144">${local(start)}</text><text x="338" y="144" text-anchor="end">${local(data.at(-1).time)}</text></g><path d="${path}" fill="none" stroke="var(--series)" stroke-width="2"/><circle cx="${x(latest)}" cy="${y(latest)}" r="4" fill="var(--series)"/><path class="cross" stroke="currentColor"/></svg><output>${local(latest.time)} · ${fmt(latest[key], key === "hull" ? "%" : "")}</output><details ${open ? "open" : ""}><summary>采样表</summary><div class="samples">${rows(
        data
          .slice()
          .reverse()
          .map((p) => [local(p.time), fmt(p[key], "", 1)]),
      )}</div></details>`,
    );
    const plot = $("trend").querySelector("svg");
    plot.onpointermove = (e) => {
      const box = plot.getBoundingClientRect(),
        pos = (350 * (e.clientX - box.left)) / box.width;
      const p = data.reduce((a, b) => (Math.abs(x(a) - pos) < Math.abs(x(b) - pos) ? a : b));
      plot.querySelector(".cross").setAttribute("d", `M${x(p)} 14v105`);
      $("trend").querySelector("output").textContent = local(p.time) + " · " + fmt(p[key], "", 1);
    };
    plot.onpointerleave = () => plot.querySelector(".cross").removeAttribute("d");
  }
  function events(list, dropped) {
    put(
      "events",
      `<div class="feed">${list.map((e) => `<div><small>${local(e.time)}　${esc(e.kind)}</small>${esc(e.text)}</div>`).join("") || "<p>暂无事件</p>"}</div>` +
        (dropped ? `<p>较早的 ${dropped} 条记录已移出</p>` : ""),
    );
  }
  function setupReplay() {
    const select = $("records");
    select.hidden = !invoke;
    if (invoke)
      invoke("archive", { mode: "read", record: null })
        .then((list) => {
          if ($("records") !== select) return;
          // Do not present old synthetic recordings as real flights or delete them on upgrade.
          saved = list.filter((r) => !r.simulated);
          saved.forEach((r, i) =>
            select.add(new Option(`本机 · ${new Date(r.id).toLocaleString()}`, String(i))),
          );
        })
        .catch((err) => notice(String(err)));
    select.onchange = () => {
      replay = select.value === "" ? null : saved[Number(select.value)];
      toEnd();
    };
    function toEnd() {
      $("cursor").max = Math.max(0, (replay || session).history.length - 1);
      $("cursor").value = $("cursor").max;
      render();
    }
    $("incident").onclick = () => {
      const capture = structuredClone(replay || snapshot());
      replay = { ...capture, history: capture.incident, incident: [] };
      toEnd();
    };
    $("freeze").onclick = () => {
      replay = replay ? null : structuredClone(snapshot());
      select.value = "";
      toEnd();
    };
    $("cursor").oninput = () => {
      if (!replay) replay = structuredClone(snapshot());
      render();
    };
  }
  function blackBox() {
    const r = replay || session,
      a = r.stats,
      slider = $("cursor");
    $("incident").hidden = !r.incident?.length;
    $("freeze").textContent = replay ? "返回实时" : "冻结回放";
    slider.max = Math.max(0, r.history.length - 1);
    if (!replay) slider.value = slider.max;
    const point = r.history[Number(slider.value)];
    put(
      "point",
      point
        ? rows([
            ["时间", local(point.time)],
            ["速度", fmt(point.speed, " m/s")],
            // Older recordings may still contain the SDK's in-space placeholder.
            ["雷达高度", fmt(Vega.altitudeMeters(point.radar), " m", 1)],
            ["垂直速度", fmt(point.vertical, " m/s", 1)],
            ["起落架", gearText[point.gear]],
            ["接地状态", yes(point.landed, "已接地", "未接地")],
            ["海拔", fmt(Vega.altitudeMeters(point.altitude), " m")],
            ["护盾", pct(point.shield)],
            ["过载", fmt(point.g, " G", 1)],
            ["告警", point.alarms.join(" · ")],
          ])
        : "暂无采样",
    );
    put(
      "stats",
      rows([
        ["有效连接", clock(a.online)],
        ["飞行时长", clock(a.flight)],
        ["积分航程", a.distance == null ? null : fmt(a.distance / 1000, " km", 2)],
        ["最大速度", fmt(a.maxSpeed, " m/s")],
        ["峰值过载", fmt(a.peak, " G", 1)],
        ["氢燃料消耗", fmt(a.hydrogen, " 个百分点", 2)],
        ["量子燃料消耗", fmt(a.quantum, " 个百分点", 2)],
        ["导弹告警", a.missiles],
        ["诱饵弹消耗", a.decoy],
        ["噪声场消耗", a.noise],
        ["UEC 变化", a.uec],
      ]) +
        `<details ${$("stats").querySelector("details")?.open ? "open" : ""}><summary>最近航段 · 起始时间 / 时长</summary>${rows((a.legs || []).map((leg) => [local(leg.time), clock(leg.seconds)]))}</details>`,
    );
    chart(r.history, "speed");
    events(r.log, r.dropped);
  }
  function render() {
    lastUI = performance.now();
    station(pin || session.view);
    const s = session.state;
    $("follow").setAttribute("aria-pressed", String(!pin));
    $("follow").textContent = pin ? "已固定 · 跟随" : "跟随场景";
    $("source").textContent = (source === "mirror" ? "只读 · " : "") + connection[status];
    $("source").className = status === "connected" ? "good" : "amber";
    if (invoke) {
      const ready = source === "live" && status === "connected";
      $("waiting").hidden = ready;
      $("share").disabled = !ready && !sharing;
      $("manageDevices").disabled = !ready && !devices?.active;
      $("record").disabled = $("purge").disabled || (!ready && !recording);
    }
    const mode = s.mode || [null, "步行", "舱外活动", "就座"][s.movement] || [null, "主菜单", "加载中", "游戏中"][s.game];
    put(
      "identity",
      (s.ship || s.player ? `<b>${esc(s.ship || s.player)}</b>` : "") +
        (mode ? `<span>${esc(mode)}</span>` : "") +
        (s.path.length ? `<small>${icon("location")}${esc(s.path.at(-1))}</small>` : ""),
    );
    $("alert").hidden = !session.alarms.length;
    const alerts = session.alarms.join("　/　");
    if ($("alert").textContent !== alerts) $("alert").textContent = alerts;
    $("activity").textContent =
      (recording ? "● 记录中　" : "") +
      (devices?.active ? "局域网副屏已开启　" : "") +
      (sharing ? "本机共享已开启　" : "") +
      (source === "idle"
        ? invoke
          ? "等待连接 · 未采集数据"
          : "请从 Windows 客户端打开只读副屏"
        : source === "mirror"
          ? "共享会话 · 只读"
          : accessLabel());
    describeLink();
    $("stamp").textContent = `SC 5.0.4　/　${local(s.time)}`;
    if (current === "flight" || current === "combat") vessel(s);
    if (current === "flight") instruments(s);
    present(s);
    if (current === "combat") {
      defense(s);
      chart(session.history, "hull");
      events(
        session.log.filter((e) => ["告警", "操控", "防御"].includes(e.kind)),
        session.dropped,
      );
    }
    if (current === "engineering") engineering(s);
    if (["mission", "life", "quantum"].includes(current)) navigation(s);
    if (current === "life") {
      life(s);
      chart(session.history, "heart");
    }
    if (current === "deck") deck(s);
    if (current === "perf") perf(s);
    if (current === "log") blackBox();
    if ($("wrist").open) wrist(s);
    outputs();
  }
  function snapshot() {
    const { history, log, stats, dropped, incident = [] } = session;
    return { id: recording, simulated: false, history, log, stats, dropped, incident };
  }
  async function finishRecording() {
    if (!recording) return;
    const record = structuredClone(snapshot());
    recording = 0;
    $("record").checked = false;
    await writing;
    await invoke("archive", { mode: "save", record });
  }
  function persist() {
    if (!recording || writing || lastSaved === session.history.at(-1)?.time) return;
    lastSaved = session.history.at(-1)?.time;
    writing = invoke("archive", { mode: "save", record: snapshot() })
      .catch((err) => {
        recording = 0;
        $("record").checked = false;
        notice(String(err));
      })
      .finally(() => (writing = null));
  }
  function publish() {
    const { state, alarms, history, log, view, stats, dropped, trip, incident = [] } = session;
    if (devices?.active) devices.publish({ state, alarms, view, trip, status });
    if (!sharing || publishing) return;
    publishing = true;
    invoke("publish", {
      snapshot: JSON.stringify({ state, alarms, history, log, view, stats, dropped, trip, incident, status }),
    })
      .catch((err) => notice(String(err)))
      .finally(() => (publishing = false));
  }
  function shareUI(url) {
    sharing = !!url;
    $("share").textContent = sharing ? "关闭共享" : "开启只读共享";
    $("url").hidden = !sharing;
    $("url").value = url;
  }
  function connect() {
    if (swapping || login === "pending") return;
    const armed = $("armed").checked;
    if (login === "saved") return switchTo({ mode: "saved", armed });
    const port = $("port").valueAsNumber;
    if (!Number.isInteger(port) || port < 1024 || port > 65535)
      return linkProblem("请输入 1024–65535 之间的整数端口。");
    const secret = $("secret").value.trim();
    if (!/^[\x20-\x7e]{1,128}$/.test(secret)) {
      $("secret").value = "";
      return linkProblem("请粘贴游戏遥测口令（1–128 个可打印 ASCII 字符），不是账号密码。");
    }
    return switchTo({ mode: "manual", secret, port, armed, remember: canRemember && $("rememberLink").checked });
  }
  function busyLink(busy) {
    linkDialog.querySelectorAll("input,button").forEach((el) => (el.disabled = busy));
  }
  async function switchTo(request) {
    if (swapping || !invoke) return;
    const startup = request.mode === "startup";
    const live = request.mode !== "disconnect";
    linkProblem();
    busyLink(true);
    $("secret").value = "";
    $("armed").checked = false;
    swapping = true;
    try {
      await finishRecording();
      if (!linkDialog.open) return;
      let info;
      try {
        info = await invoke("source", { request });
      } catch (error) {
        if (!startup && request.mode !== "saved") throw error;
        canRemember = true;
        loginState("unreadable");
        return linkProblem("无法使用已保存的口令，可手动连接。请检查本机权限。");
      }
      if (startup) {
        canRemember = !!info.available;
        loginState(info.port == null ? "off" : "saved");
        if (info.port == null) return;
      } else if (request.remember) loginState("pending");
      else if (login === "pending") loginState("off");
      activePort = info.port;
      if (activePort != null) $("port").value = activePort;
      awaitingFirstFrame = live;
      linkInfo = null;
      lastFrame = 0;
      nextReady = 0;
      shareUI("");
      devices?.reset();
      recording = 0;
      $("record").checked = false;
      actions = [];
      armed = false;
      voiceId = 0;
      pin = null;
      current = "";
      session = new Session();
      source = live ? "live" : "idle";
      status = live ? "connecting" : "idle";
      if (live) schedule(session, 0);
      else linkDialog.close();
      render();
    } catch {
      linkProblem("无法切换数据源，请确认当前记录已保存，然后重新启动 VEGA。");
    } finally {
      if (request.mode === "manual") request.secret = null;
      busyLink(false);
      swapping = false;
      if (startup && !activePort) $("secret").focus({ preventScroll: true });
    }
  }
  if (invoke) {
    $("native").hidden = false;
    $("platform").hidden = true;
    $("linkButton").hidden = false;
    $("linkButton").onclick = openLink;
    $("linkSettings").onclick = () => {
      $("preferences").close();
      openLink();
    };
    $("dismissLink").onclick = () => linkDialog.close();
    $("armed").onchange = describeLink;
    $("port").oninput = describeLink;
    $("secret").onkeydown = (e) => {
      if (e.key === "Enter" && !e.repeat && !e.isComposing) {
        e.preventDefault();
        connect();
      }
    };
    $("connect").onclick = connect;
    $("disconnect").onclick = () => {
      if (source === "live") switchTo({ mode: "disconnect" });
    };
    linkDialog.oncancel = (e) => {
      if (swapping || $("forgetLink").disabled) e.preventDefault();
    };
    $("forgetLink").onclick = async () => {
      busyLink(true);
      linkProblem();
      try {
        await invoke("forget_link");
        loginState("off");
        $("armed").checked = false;
        describeLink();
      } catch {
        linkProblem("未能删除本机口令，请检查文件权限后重试。");
      } finally {
        busyLink(false);
        if (login === "off") $("secret").focus({ preventScroll: true });
      }
    };
    $("share").onclick = async () => {
      try {
        shareUI(await invoke("share", { enabled: !sharing }));
        publish();
      } catch (err) {
        $("result").textContent = String(err);
      }
    };
    $("url").onclick = () => $("url").select();
    $("record").onchange = async () => {
      if (!$("record").checked) {
        $("record").disabled = $("purge").disabled = true;
        try {
          await finishRecording();
        } catch (err) {
          $("result").textContent = String(err);
        } finally {
          $("purge").disabled = false;
          $("record").disabled = status !== "connected";
        }
      } else {
        recording = Date.now();
        lastSaved = null;
        persist();
      }
    };
    $("purge").onclick = async () => {
      if (!confirm("停止记录并永久清空本机黑匣子？")) return;
      recording = 0;
      $("record").checked = false;
      await writing;
      try {
        await invoke("archive", { mode: "clear", record: null });
        saved = [];
        replay = null;
        current = "";
        render();
        $("result").textContent = "本机记录已清空";
      } catch (err) {
        $("result").textContent = String(err);
      }
    };
  }
  let lastPublish = 0;
  // A scheduled read belongs to one session only. Idle windows never poll the native feed.
  function schedule(owner, delay) {
    setTimeout(() => {
      if (owner === session) update(owner);
    }, delay);
  }
  async function update(owner) {
    const previous = session.state,
      oldStatus = status,
      oldArmed = armed;
    let boundary = false;
    try {
      if (swapping) return;
      if (source === "live") {
        const batch = await invoke("frames");
        if (swapping || session !== owner) return;
        if (!batch) throw Error("missing link");
        boundary = session.generation !== batch.generation || epoch !== batch.epoch || batch.dropped > 0;
        if (session.generation !== batch.generation) {
          session.disconnect();
          session.generation = batch.generation;
        }
        if (epoch !== batch.epoch) {
          editing = false;
          first = null;
        }
        epoch = batch.epoch;
        actions = batch.actions;
        armed = batch.armed;
        linkInfo = {
          received: batch.received,
          age_ms: batch.age_ms,
          retry_ms: batch.retry_ms,
          action_state: batch.action_state,
        };
        if (status !== batch.status) {
          session.record("连接", connection[batch.status]);
          status = batch.status;
        }
        if (status !== "connected") session.disconnect();
        if (batch.dropped) session.record("系统", `队列移出 ${batch.dropped} 帧 · 事件可能不完整`);
        for (const frame of batch.frames) {
          const before = session.sequence;
          if (session.accept(frame)) {
            lastFrame = performance.now();
            if (before != null && session.sequence !== before + 1n) boundary = true;
          }
        }
        if (status === "connected" && (session.state.time == null || performance.now() - lastFrame > 1600))
          throw Error("stale");
        if (batch.credential === "saved" && login === "pending") loginState("saved");
        if (batch.credential === "forgotten" || batch.credential === "cancelled") loginState("off");
        if (batch.credential === "forget_failed") {
          loginState("unreadable");
          linkProblem("口令已失效，但未能自动删除，请手动忘记口令。");
        }
        if (batch.credential === "save_failed") {
          loginState("off");
          awaitingFirstFrame = false;
          const message = "游戏已连接，但口令未保存。请检查 Windows 账户和目录权限。";
          if (linkDialog.open) linkProblem(message);
          else notice(message);
        }
        if (awaitingFirstFrame && status === "connected") {
          awaitingFirstFrame = false;
          linkDialog.close();
        }
        if (status === "unauthenticated" || status === "incompatible") awaitingFirstFrame = false;
      } else if (source === "mirror" && token) {
        const response = await fetch("/screen", {
          headers: { Authorization: `Bearer ${token}` },
          cache: "no-store",
          signal: AbortSignal.timeout(1500),
        });
        if (!response.ok) throw Error("lost");
        const snap = await response.json();
        status = snap.status;
        Object.assign(session, snap);
      }
      persist();
      const s = session.state,
        now = performance.now();
      const urgent =
        boundary ||
        status !== oldStatus ||
        oldArmed !== armed ||
        current !== (pin || session.view) ||
        previous.key !== s.key ||
        previous.seat !== s.seat ||
        previous.approach !== s.approach ||
        previous.gear !== s.gear ||
        previous.landed !== s.landed ||
        previous.missile !== s.missile ||
        session.alarms.join("　/　") !== $("alert").textContent;
      if (urgent) stopMotion();
      // Every incoming flight frame reaches the gauges. Do not redraw tables or charts on RAF.
      if (urgent || now - lastUI >= 190) render();
      else if (previous !== s) present(s);
      if ((sharing || devices?.active) && (urgent || now - lastPublish >= 90)) {
        lastPublish = now;
        publish();
      }
    } catch {
      if (owner !== session) return;
      if (source === "mirror") {
        session = new Session();
        replay = null;
        voiceId = 0;
      } else session.disconnect();
      status = "lost";
      armed = false;
      actions = [];
      render();
      publish();
    } finally {
      // Native reads already wait for data (or a bounded status heartbeat), with one read in flight.
      if (source === "mirror") schedule(session, status === "connected" ? 100 : 250);
      else if (source === "live" && owner === session)
        schedule(owner, swapping || status !== "connected" ? 75 : 0);
    }
  }
  const devices = invoke
    ? Lan.host(invoke, views, () => {
        if (!swapping) {
          render();
          publish();
        }
      })
    : null;
  if (remote) {
    $("platform").textContent = "局域网只读副屏 · 仅显示实时数据。可将本页添加到主屏幕，停止共享后需重新配对。";
    const savedPanel = pref("lanPanel", null);
    if (Object.hasOwn(views, savedPanel)) pin = savedPanel;
    Lan.join({
      assign(panel) {
        if (panel === "resume") return;
        navigate(panel === "follow" ? null : panel);
      },
      clear() {
        stopMotion();
        session = new Session();
        status = "lost";
        voiceId = 0;
        if (editor.open) editor.close();
        if ($("wrist").open) $("wrist").close();
        put("wristData", "");
        $("wristSignal").textContent = "";
        current = "";
        render();
      },
      accept(packet) {
        const s = packet.state,
          previous = session.state;
        if (!Object.hasOwn(views, packet.view) || !Object.hasOwn(connection, packet.status))
          throw Error("Invalid display");
        status = packet.status;
        const urgent =
          previous.key !== s.key ||
          previous.gear !== s.gear ||
          previous.approach !== s.approach ||
          previous.landed !== s.landed ||
          current !== (pin || packet.view) ||
          session.alarms.join("　/　") !== packet.alarms.join("　/　");
        session.state = s;
        session.trip = packet.trip;
        session.view = packet.view;
        for (const text of packet.alarms) if (!session.alarms.includes(text)) session.record("告警", text);
        session.alarms = packet.alarms;
        // The remote charts only contain samples observed after admission, never the host's black box.
        const last = session.history.at(-1);
        if (s.time != null && (!last || s.time - last.time >= 1000 || s.time < last.time)) {
          const gap = !last || s.time <= last.time || s.time - last.time > 2100;
          session.history.push({
            time: s.time,
            heart: s.heart,
            hull: s.hull,
            key: s.key,
            heartBreak: gap,
            break: gap || last.key !== s.key,
          });
          if (session.history.length > 61) session.history.shift();
        }
        if (urgent) stopMotion();
        if (urgent || performance.now() - lastUI >= 180) render();
        else present(s);
      },
    });
    return;
  }
  if (token) $("platform").textContent = "只读副屏 · 主机关闭共享或停止更新后，本屏自动清除读数。";
  render();
  if (invoke) {
    openLink();
    switchTo({ mode: "startup" });
  }
  if (token) schedule(session, 0);
})();
