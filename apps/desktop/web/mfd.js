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
  const { icon, interpolate } = Hud;
  const caption = (label, mark) => `${mark ? icon(mark) : ""}${esc(label)}`;
  const rows = (items, cls = "") =>
    `<dl class="${cls}">${items
      .map(([key, value, mark]) => `<div><dt>${caption(key, mark)}</dt><dd>${esc(value)}</dd></div>`)
      .join("")}</dl>`;
  const value = (title, n, unit = "", mark) =>
    `<div class="figure"><small>${caption(title, mark)}</small><strong>${esc(n)}</strong> ${unit ? `<small>${esc(unit)}</small>` : ""}</div>`;
  const meter = (title, n, mark) =>
    `<div class="meter">${mark ? icon(mark) : ""}<div class="line">${esc(title)}<b>${pct(n)}</b></div>
      <progress aria-label="${esc(title)}" max="100" value="${n ?? 0}" ${n == null ? "hidden" : ""} title="${esc(title)} ${pct(n)}"></progress></div>`;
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
  const panelIcons = {
    defence: "combat",
    weapons: "weapons",
    supply: "powerplants",
    lights: "impact",
    axes: "gsafe",
    contract: "mission",
    events: "log",
    trend: "perf",
    actor: "person",
    progress: "drive",
    leg: "navigate",
    vitals: "health",
    environment: "helmet",
    runtime: "cpu",
    server: "server",
    net: "signal",
    diagnostic: "ping",
    stats: "clock",
  };
  const panel = (title, id) => `<section class="panel ${id}Panel">
    <h2>${caption(title, panelIcons[id])}<span class="code">${titles[id]}</span></h2><div id="${id}"></div></section>`;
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
  // Localized presentation only. Never generate an executable key from this metadata alone.
  const catalog = JSON.parse($("catalog").textContent);
  const buttons = new Map(Object.entries(catalog.feedback));
  const labels = new Map(Object.entries(catalog.labels));
  const protectedIds = new Set(catalog.protected.map((name) => name.toLowerCase()));
  const pageSize = 15;
  let actionPage = 0,
    review = null;
  const actionReview = $("actionReview");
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
    recording = false,
    archiveRevision = 0,
    sharing = false,
    hiddenByHost = false,
    suspended = false,
    visibility = 0,
    reading = null,
    scheduled;
  let saved = [],
    replay = null,
    voiceId = 0,
    previousHaptic = 0,
    swapping = false;
  let lastUI = 0,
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
  $("settings").innerHTML = icon("settings");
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
      actionReview.open ||
      $("overviewEditor").open ||
      $("connectionDialog").open ||
      e.target.matches("select,input")
    )
      return;
    if (/^\d$/.test(e.key)) navigate(Object.keys(views)[Number(e.key) - 1] ?? null);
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
    $("savedStatus").textContent =
      {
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
    empty: "游戏返回了空清单 · 请检查游戏场景及 Actions 开关",
  };
  function accessLabel() {
    if (source !== "live") return "";
    if (status !== "connected" || !linkInfo) return "操控锁定";
    return linkInfo.action_state === "ready" && armed
      ? `本屏手动授权 · 游戏列出 ${actions.length} 项`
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
    $("connect").textContent =
      ($("armed").checked ? "手动授权 · " : "只读") + (live ? "重新连接" : "连接游戏");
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
  const bearing = `<div id="bearing" aria-label="航向"></div>`;
  const instrument = (field, title, code, mark, approach = false) =>
    `<dl class="instrument${approach ? " approachGauge" : ""}"><div>
      <dt>${icon(mark)}${title}<small>${code}</small></dt><dd id="${field}"></dd>
    </div></dl>`;
  const gauges = `<div id="flight" role="group" aria-label="飞行仪表">
    <div class="speedBlock">${Hud.speedTape}<div class="figure">
      <small>${icon("engines")}速度 <b>SPD</b></small>
      <strong id="velocity"></strong> <span id="speedUnit">m/s</span>
    </div></div>
    <div class="heading">${bearing}<small id="density"></small>
      <small class="good" hidden id="touchdown">已接地 · 飞行计时停止</small></div>
    ${instrument("radar", "雷达高度", "R-ALT", "radar", true)}
    ${instrument("altitude", "海拔高度", "ALT", "altitude")}
    ${instrument("vertical", "垂直速度", "V/S", "vertical", true)}
    ${instrument("loadFactor", "实时过载", "G", "gravity_generators")}
  </div>`;
  const ship = (instruments = "") => `<section class="core" aria-label="战术投影">
    ${instruments}
    <section class="vessel">
      <div class="shipBar"><h2>${icon("ship")}舰船状态</h2><small id="shipTitle"></small><button id="projectionToggle" hidden></button></div>
      ${instruments ? "" : bearing}
      <div class="scope">
        <svg viewBox="-200 -200 400 400" aria-hidden="true">
          <g id="arcs" fill="none"></g>
          <use class="shipMark" href="#sc-ship" x="-58" y="-58" width="116" height="116"/>
        </svg>
        <div id="faces"></div>
      </div>
      <div id="approach" hidden aria-label="进近仪表"></div><div id="health"></div>
    </section>
  </section>`;
  let inspectShields = false;
  const powerMap = `<section class="schematic"><div id="busHeader"></div><div class="projection">${Hud.blueprint()}</div><div id="systemDetail"></div></section>`;
  let selectedSystem = "powerplants";
  const phases = [null, "已关闭", "待机", "启动与校准", "航行中", "冷却"];
  const mission = panel("当前追踪任务", "contract");
  const locationFocus = `<section class="panel locationPanel"><h2>${icon("location")}位置层级<span class="code">LOC</span></h2>
    <div class="positionReadout">${Hud.globe.replaceAll("azimuth", "navAzimuth")}<div id="location"></div></div>
    <small>仅显示当前位置层级，非实时星图</small></section>`;
  const transit = `<section class="transit" aria-label="量子航程">
    <div id="route"><div id="endpoints" class="endpoints"></div><div id="arrival"></div></div></section>`;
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
  const brief = (key) => `<section class="brief ${key}Brief">
    <h2><button data-open="${key}" aria-label="打开${views[key]}">${icon(key)}${views[key]}
      <small id="tag-${key}"></small><span aria-hidden="true">›</span></button></h2>
    <div id="brief-${key}"></div></section>`;
  const deckLink =
    source === "mirror"
      ? `<div class="consoleLink">飞控状态<small>只读副屏</small></div>`
      : `<button class="consoleLink" data-open="deck" aria-label="打开操控台">操控台 ›<small id="tag-deck"></small></button>`;
  const layouts = {
    flight:
      ship(gauges) +
      brief("combat") +
      `<section class="brief fuelBrief"><h2>${icon("fuel")}推进储备</h2><div id="fuel"></div></section>` +
      brief("engineering") +
      brief("quantum") +
      brief("mission") +
      `<div class="personal">${brief("life")}
        <section class="brief personBrief"><h2>${icon("helmet")}角色与环境</h2><div id="brief-person"></div></section>
        ${brief("perf")}</div>
       <div class="quick" id="switches">${deckLink}<div id="switchStates"></div>${customButton}</div>`,
    combat: defence + ship() + combat + panel("舰体变化 · %", "trend") + activity,
    engineering:
      powerMap +
      panel("系统供电", "supply") +
      panel("告警指示灯", "lights") +
      panel("六轴反馈 · 阻力 / 阻尼", "axes"),
    quantum: transit + panel("量子引擎", "progress") + panel("航段信息", "leg") + mission,
    mission: mission + locationFocus + panel("角色与经济", "actor"),
    life:
      panel("生命体征", "vitals") +
      panel("周围环境", "environment") +
      panel("心率 · BPM", "trend") +
      panel("角色信息", "actor") +
      mission,
    deck: `<section class="panel deckSetup">
        <h2>${icon("deck")}操控台<span class="code">ACTIONS</span></h2>
        <div id="deckContext"></div><div id="deckStats"></div>
        <p id="deckHint" role="status"></p>
        <button id="edit" aria-pressed="false">调整顺序</button>
      </section>
      <section class="actionBrowser" aria-label="游戏动作清单">
        <div class="deckTools">
          <input id="deckSearch" type="search" aria-label="搜索游戏动作" placeholder="搜索中文名或动作 ID" autocomplete="off" spellcheck="false" />
          <select id="deckCategory" aria-label="按游戏分类筛选"></select>
          <div class="deckPager">
            <button id="previousKeys" aria-label="上一页">‹</button>
            <span id="pageState" aria-live="polite"></span>
            <button id="nextKeys" aria-label="下一页">›</button>
          </div>
        </div>
        <div id="keys" role="group" aria-label="游戏操作"></div>
      </section>`,
    perf:
      panel("客户端 · 帧耗时", "runtime") +
      panel("服务器与分片", "server") +
      panel("网络链路", "net") +
      panel("数据源", "diagnostic"),
    log:
      `<section class="panel line logControls"><h2>${icon("log")}航行记录</h2>
      <select id="records" aria-label="回放记录"><option value="">本次会话</option></select>
      <button id="incident" hidden>查看事故片段</button><button id="freeze">冻结回放</button></section>
      <section class="panel replayPanel"><h2>${icon("perf")}飞行回放 · 速度 m/s</h2><div id="trend"></div>
      <input type="range" id="cursor" min="0" value="0" aria-label="回放时间"><div id="point"></div></section>` +
      panel("事件日志", "events") +
      panel("航程统计 · 应用估算", "stats"),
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
    closeReview();
    window.scrollTo(0, 0);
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
    if (name === "deck") {
      actionPage = 0;
      $("deckSearch").oninput = $("deckCategory").onchange = () => {
        actionPage = 0;
        deck(session.state);
      };
      $("previousKeys").onclick = () => changePage(-1);
      $("nextKeys").onclick = () => changePage(1);
      $("edit").onclick = () => {
        editing = !editing;
        first = null;
        deck(session.state);
      };
    }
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
      <div><small>雷达高度</small><strong id="landingRadar"></strong>${radar == null ? "" : " <span>m</span>"}</div>
      <div class="${danger}"><small>垂直速度</small><strong id="landingVertical"></strong> <span>m/s</span></div>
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
    put("health", meter("舰体完整度", s.hull, "ship") + meter("护盾总量", s.shield, "combat"));
  }
  // Presentation only: the native host reduces all input independently of this tween.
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
    if (suspended) return;
    if (document.hidden || linkDialog.open || $("preferences").open || editor.open) {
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
  // Windows can minimize before WebView2 changes visibility. Treat both signals as
  // presentation hints only: neither may start, stop or replace a host session.
  function visibilityChanged() {
    if (!invoke) return present(session.state, true);
    const pause = hiddenByHost || document.hidden;
    if (pause === suspended) return;
    suspended = pause;
    visibility++;
    stopMotion();
    if (pause) {
      clearTimeout(scheduled);
      armed = false;
      closeReview();
      window.speechSynthesis?.cancel();
      spokenAlarm = null;
    } else if (source === "live") {
      lastUI = -Infinity;
      schedule(session, 0);
    } else render();
  }
  if (invoke) window.vegaBackground = (hidden) => {
    hiddenByHost = hidden;
    visibilityChanged();
  };
  document.addEventListener("visibilitychange", visibilityChanged);
  for (const dialog of [linkDialog, $("preferences"), editor]) {
    dialog.addEventListener("close", () => present(session.state, true));
  }
  const trio = (items) =>
    `<div class="trio">${items
      .map(
        ([label, reading, mark, warn]) =>
          `<div class="${warn ? "danger" : ""}">${icon(mark)}<small>${warn ? "! " : ""}${label}</small><strong>${esc(reading)}</strong></div>`,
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
          return `<span role="img" data-power="${key}" data-state="${state}" title="${label}" aria-label="${label}">${icon(key)}${circuitLabels[key] ?? powerNames[key]}<b>${yes(on, "✓", "!")}</b></span>`;
        })
        .join(""),
    );

    text("tag-combat", s.preset || "编组 —");
    const threats = [
      ["导弹", s.missile, "导弹来袭", "missile"],
      ["受击", s.hit, "舰体受击", "impact"],
      ["接近", s.prox, "接近警告", "proximity"],
    ];
    const ready =
      s.weapons.length && s.weapons.every((w) => typeof w.ready_to_fire === "boolean")
        ? `${s.weapons.filter((w) => w.ready_to_fire).length} / ${s.weapons.length}`
        : null;
    put(
      "brief-combat",
      `<div class="threats">${threats
        .map(
          ([name, active, warning, mark]) =>
            `<span class="${active ? "danger" : active === false ? "clear" : ""}">${icon(mark)}${active ? `! ${warning}` : `${name} ${active === false ? "无警报" : "—"}`}</span>`,
        )
        .join("")}</div>` +
        trio([
          ["可开火", ready, "weapons"],
          ["诱饵弹", fmt(s.decoy), "decoy", s.decoy != null && s.decoy <= 5],
          ["噪声场", fmt(s.noise), "noise"],
        ]),
    );

    const d = s.debug;
    text("tag-perf", d ? `丢包 ${fmt(d.network?.packet_loss_percent, "%", 2)}` : "无调试数据");
    put(
      "brief-perf",
      trio([
        ["本机 FPS", fmt(d?.fps, "", 1), "cpu"],
        ["服务端 FPS", fmt(d?.server?.fps, "", 1), "server"],
        ["延迟 ms", fmt(d?.network?.ping_ms), "signal"],
      ]),
    );
    put(
      "brief-person",
      rows([
        ["饱食度", pct(s.food), "food"],
        ["水分", pct(s.water), "water"],
        ["犯罪等级", s.crime, "crime"],
        ["禁火区", yes(s.safe, "是", "否"), "safe"],
        ["环境辐射率", fmt(s.radiation, "", 3), "radiation"],
        ["余额", balance(s.uec), "credits"],
      ]),
    );
    text("tag-life", `体温 ${fmt(s.temperature, " °C", 1)}`);
    put(
      "brief-life",
      trio([
        ["生命值", pct(s.health), "health", s.health != null && s.health < 25],
        ["血氧", pct(s.oxygen), "oxygen", s.oxygen != null && s.oxygen < 25],
        ["心率 BPM", fmt(s.heart), "life"],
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
        ? `<span>剩余 <b>${s.remaining == null ? "—" : fmt(s.remaining / 1000, " km")}</b></span>
         <span>抵达倒计时 <b>${clock(s.eta)}</b></span>`
        : meter("引擎启动", s.spool) + meter("目标校准", s.calibration);
    put(
      "brief-quantum",
      `<div class="flightRoute"><b>${esc(s.path.at(-1))}</b><span aria-hidden="true">${icon("navigate")}</span><b class="${s.destination ? "" : "unavailable"}">${esc(destination)}</b></div>` +
        `<div class="routeDetail">${detail}</div>`,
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
    const completion = pctNumber(c?.objectives_completed, c?.objectives_total);
    const track =
      completion == null
        ? ""
        : `<progress max="100" value="${completion}" aria-label="可见目标进度" title="${pct(completion)}"></progress>`;
    put(
      "brief-mission",
      c
        ? `<b title="${title}">${title}</b><span title="${objective}">${icon("target")}${objective}</span>${track}<small>${icon("clock")}距截止 ${clock(left)}</small>`
        : `<span>${contractHint(s)}</span>`,
    );
  }
  // All three resources have a measured ratio. Leave the scale blank for an absent reading.
  function fuelDial(label, value, mark) {
    const reading = Number.isFinite(value) && value >= 0 && value <= 100 ? value : null;
    const arc = 'd="M15.36 70 A40 40 0 1 1 84.64 70" pathLength="100"';
    return `<div class="fuelDial" title="${label} ${pct(reading)}">
      <svg viewBox="0 0 100 78" aria-hidden="true" fill="none" stroke-width="11">
        ${
          reading == null
            ? ""
            : `<path ${arc} stroke="var(--track)"/>
          <path ${arc} stroke="var(--series)" stroke-dasharray="${reading} 100"/>
          <path ${arc} stroke="var(--glass)" stroke-dasharray="1 9" stroke-dashoffset=".5" stroke-width="13"/>`
        }
      </svg><b>${pct(reading)}</b><small>${caption(label, mark)}</small></div>`;
  }
  function instruments(s) {
    systemsBrief(s);
    routeBrief(s);
    text("density", `大气 ${fmt(s.density, " kg/m³", 2)}`);
    $("touchdown").hidden = !(s.approach && s.landed === true);
    $("density").hidden = !$("touchdown").hidden;
    put(
      "fuel",
      fuelDial("氢燃料", s.hydrogen, "hydrogen") +
        fuelDial("量子燃料", s.quantum, "drive") +
        fuelDial("加力储备", s.boost, "engines"),
    );
    if (source !== "mirror") {
      const manual = armed && s.pilot && status === "connected" && linkInfo?.action_state === "ready";
      text(
        "tag-deck",
        manual ? `手动 · ${actions.length} 项` : status === "connected" && !armed ? "只读" : "已锁定",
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
      `<div class="warning ${s.missile ? "danger" : ""}">${icon("missile")}${s.missile == null ? "导弹指示未知" : yes(s.missile, "导弹来袭", "未报告导弹来袭")}</div>` +
        rows([
          ["受击指示", yes(s.hit, "受击", "正常"), "impact"],
          ["接近指示", yes(s.prox, "接近", "正常"), "proximity"],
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
          [
            "距截止",
            c.ends_at_unix_ms == null ? "—" : clock(Math.max(0, (c.ends_at_unix_ms - s.time) / 1000)),
          ],
        ])
      : `<p>${contractHint(s)}</p>`;
    const scope =
      current === "mission"
        ? `<small>游戏遥测仅提供当前追踪任务。请在游戏内查看全部已接任务，切换追踪后这里会自动同步。</small>`
        : "";
    put("contract", details + scope);
    put(
      "location",
      `<h3>${esc(s.path.join("　/　"))}</h3>` +
        rows([
          ["当前管辖", s.jurisdiction],
          ["禁火区", yes(s.safe, "是", "否"), "safe"],
          ["犯罪等级", s.crime, "crime"],
        ]),
    );
    put(
      "actor",
      (current === "mission"
        ? Hud.helmet
        : rows(
            [
              ["犯罪等级", s.crime, "crime"],
              ["禁火区", yes(s.safe, "是", "否"), "safe"],
            ],
            "law",
          )) +
        rows([
          ["身份", s.player, "person"],
          ["移动状态", [null, "步行", "舱外活动", "就座"][s.movement]],
          ["座位", s.seat, "helmet"],
          ["职责", [null, "驾驶员", "炮手", "船员"][s.role]],
          ["余额", balance(s.uec), "credits"],
        ]),
    );
    put(
      "progress",
      `<h3>${phases[s.phase] ?? "状态未知"}</h3>` +
        meter("引擎启动", s.spool, "drive") +
        meter("目标校准", s.calibration, "target"),
    );
    // Keep long, scrollable names mounted while the time and distance count down.
    $("endpoints")?.classList.toggle("untargeted", !s.destination);
    put(
      "endpoints",
      `<div>${icon("location")}<small>当前位置</small><b>${esc(s.path.at(-1))}</b></div>
       <div class="course" aria-hidden="true">${icon("quantum")}</div>
       <div>${icon("target")}<small>目的地</small><b>${esc(s.destination)}</b></div>`,
    );
    put(
      "arrival",
      value("抵达倒计时", clock(s.eta), "", "clock") +
        rows([
          ["剩余距离", s.remaining == null ? null : fmt(s.remaining / 1000, " km"), "navigate"],
          ["预计抵达 · 本地", s.eta == null ? null : local(s.time + s.eta * 1000)],
        ]),
    );
    put(
      "leg",
      rows([
        ["量子燃料", pct(s.quantum), "drive"],
        ["本段消耗 · 估算", fmt(session.trip, " 个百分点", 2)],
        ["管辖区域", s.jurisdiction],
      ]),
    );
  }
  function life(s) {
    put(
      "vitals",
      meter("生命值", s.health, "health") +
        meter("血氧", s.oxygen, "oxygen") +
        meter("饱食度", s.food, "food") +
        meter("水分", s.water, "water") +
        rows([
          ["核心体温", fmt(s.temperature, " °C", 1), "temperature"],
          ["中毒等级", s.intoxication],
        ]),
    );
    put(
      "environment",
      Hud.helmet +
        `<div class="readouts">${value("外部温度 · °C", fmt(s.external, "", 1), "", "temperature")}${value("环境辐射率 · 原值", fmt(s.radiation, "", 3), "", "radiation")}</div>` +
        rows([
          ["大气", yes(s.breathable, "可呼吸", "不可呼吸")],
          ["重力", fmt(s.gravity, " G", 2), "gravity_generators"],
          ["气压", fmt(s.pressure, " atm", 2), "pressure"],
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
  // A snapshot is delivered with the list RPC, not repeated on each telemetry frame.
  // An empty/failed response or a new context can never reuse keys from an earlier one.
  function updateActions(batch, changedContext) {
    const snapshot = batch.actions;
    const listState =
      batch.list_state ?? (Array.isArray(snapshot) && snapshot.length ? "ready" : batch.action_state);
    if (changedContext || batch.status !== "connected" || listState !== "ready") {
      actions = [];
      actionPage = 0;
      editing = false;
      first = null;
      closeReview();
    }
    if (batch.status === "connected" && listState === "ready" && Array.isArray(snapshot)) {
      const unique = new Map();
      for (const item of snapshot) {
        const name = item?.action_name;
        if (typeof name !== "string" || !/^[!-~]+$/.test(name) || unique.has(name)) continue;
        unique.set(name, {
          action_name: name,
          category:
            typeof item.category === "string" && item.category.trim() ? item.category.trim() : "未分类",
          holdable: item.holdable === true,
        });
      }
      actions = [...unique.values()];
    }
    return listState;
  }
  const isProtected = (name) => protectedIds.has(name.toLowerCase());
  const actionLabel = (name) => buttons.get(name)?.[0] ?? labels.get(name) ?? name;
  function can(name, hold = 0) {
    const s = session.state;
    const field = buttons.get(name)?.[1];
    return (
      !suspended &&
      !pending &&
      !swapping &&
      !editing &&
      armed &&
      source === "live" &&
      status === "connected" &&
      linkInfo?.action_state === "ready" &&
      !isProtected(name) &&
      performance.now() >= nextReady &&
      allowed(s, actions, name, hold) &&
      !(field && s.disabled[field])
    );
  }
  function ordering() {
    return "order." + (session.state.key || "none");
  }
  function order() {
    return arrange(
      actions.map((a) => a.action_name),
      pref(ordering(), []),
    );
  }
  function changePage(delta) {
    actionPage += delta;
    deck(session.state);
    $("deckSearch").scrollIntoView({ block: "nearest" });
  }
  const actionMarks = new Map(
    Object.entries({
      mobiglas: "deck",
      v_power_set_off: "power",
      v_power_set_on: "power",
      v_ifcs_gsafe_on: "gsafe",
      v_ifcs_gsafe_off: "gsafe",
      v_ifcs_proximity_assist_on: "proximity",
      v_ifcs_proximity_assist_off: "proximity",
      v_ifcs_gravity_compensation_on: "gravity_generators",
      v_ifcs_gravity_compensation_off: "gravity_generators",
      v_ifcs_core_on: "cpu",
      v_ifcs_core_off: "cpu",
      v_ifcs_wind_compensation_on: "signal",
      v_ifcs_wind_compensation_off: "signal",
      v_toggle_all_doorlocks: "lock",
      v_unlock_all_doors: "unlock",
      v_power_toggle: "power",
      v_power_toggle_shields: "combat",
      v_atc_request: "signal",
      v_atc_loading_area_request: "signal",
      v_starmap: "navigate",
      v_set_quantum_mode: "quantum",
      v_toggle_qdrive_engagement: "drive",
      v_flightready: "ship",
      v_set_flight_mode: "flight",
      v_set_guns_mode: "weapons",
      v_set_scan_mode: "ping",
      v_toggle_docking_request: "target",
      v_ifcs_speed_limiter_up: "limit",
      v_ifcs_speed_limiter_down: "limit",
      v_vtol_toggle: "vertical",
      v_ifcs_toggle_esp: "target",
      v_master_mode_cycle: "flight",
      v_open_all_doors: "doors",
      v_close_all_doors: "doors",
      v_deploy_landing_system: "gear",
      v_retract_landing_system: "gear",
      v_light_amplification_on: "night",
      v_light_amplification_off: "night",
      toggleEquipHelmet: "helmet",
      toggle_flashlight: "lights",
      v_ifcs_proximity_assist_toggle: "proximity",
    }),
  );
  // Display hints, not a list of supported categories. Unrecognized categories keep the game's text.
  const categoryStyle = new Map(
    Object.entries({
      spaceship_movement: ["飞行操纵", "flight"],
      spaceship_quantum: ["量子航行", "quantum"],
      spaceship_weapons: ["舰船武器", "weapons"],
      lights_controller: ["灯光", "lights"],
      seat_general: ["座位", "helmet"],
      spaceship_power: ["电力", "powerplants"],
      spaceship_salvage: ["打捞", "ship"],
      spaceship_mining: ["采矿", "target"],
      spaceship_scanning: ["扫描", "ping"],
      spaceship_general: ["舰船通用", "ship"],
      spaceship_docking: ["对接", "target"],
      spaceship_radar: ["雷达", "sensors"],
      spaceship_target_hailing: ["通讯", "signal"],
      player: ["角色", "person"],
      player_choice: ["角色交互", "person"],
      player_emotes: ["表情动作", "person"],
      player_input_optical_tracking: ["视角追踪", "night"],
    }),
  );
  const categoryLabel = (category) => categoryStyle.get(category)?.[0] ?? category;
  function actionKey(s, { action_name: name, holdable, category }) {
    const field = buttons.get(name)?.[1];
    const state = field ? (s.switches[field] ?? s.power[field]) : null;
    const protectedKey = isProtected(name);
    const unknown = !labels.has(name);
    const toggle = typeof state === "boolean" && field !== "lock" && field !== "ping";
    let feedback = field ? yes(state) : holdable ? "轻触 / 保持" : "单次";
    if (field === "gear") feedback = gearText[s.gear] ?? "—";
    if (field === "lock") feedback = yes(state, "当前已锁", "当前已解锁");
    if (field === "ping") feedback = "单次";
    if (unknown) feedback = "需核对";
    if (protectedKey) feedback = "仅游戏内操作";
    const mark = protectedKey
      ? "lock"
      : (actionMarks.get(name) ?? field ?? categoryStyle.get(category)?.[1] ?? "deck");
    const light = toggle ? `<i class="indicator" aria-hidden="true"></i>` : "";
    const id = esc(name);
    return `<div class="key" data-active="${toggle && state}" data-protected="${protectedKey}">
      <button data-action="${id}" title="${id} · ${esc(category)}" ${!editing && !can(name) ? "disabled" : ""} class="${first === name ? "picked" : ""}">
        ${icon(mark)}<b>${esc(actionLabel(name))}</b><small>${light}${feedback}</small>
      </button>
      ${!editing && holdable && !protectedKey ? `<button data-action="${id}" data-hold="800" ${can(name, 800) ? "" : "disabled"}>保持 0.8 秒</button>` : ""}
    </div>`;
  }
  function deckHint(count) {
    if (source === "mirror") return "只读副屏 · 不共享游戏动作";
    if (source === "idle") return "连接游戏后自动读取动作清单";
    if (status !== "connected") return "等待有效遥测 · 操控已锁定";
    if (!count) return actionText[linkInfo?.list_state] ?? "正在读取动作清单";
    if (editing)
      return first
        ? `已选择「${actionLabel(first)}」，再选一个按键交换位置`
        : "选择两个按键交换位置，可跨页选择。不会发送动作。";
    if (linkInfo?.action_state === "readonly") return "只读浏览 · 在连接管理中授权并重新连接后可操作";
    return armed ? "清单来自游戏。只有手动点击才会发送动作。" : accessLabel();
  }
  function deck(s) {
    if (review && !can(review.name, review.hold)) closeReview();
    const count = actions.length;
    const category = $("deckCategory");
    const selection = category.value;
    const counts = new Map();
    for (const item of actions) counts.set(item.category, (counts.get(item.category) ?? 0) + 1);
    put(
      "deckCategory",
      `<option value="">全部分类 · ${count}</option>` +
        [...counts]
          .map(([cat, n]) => `<option value="${esc(cat)}">${esc(categoryLabel(cat))} · ${n}</option>`)
          .join(""),
    );
    if (counts.has(selection) && category.value !== selection) category.value = selection;
    const query = $("deckSearch").value.trim().toLowerCase();
    const byName = new Map(actions.map((a) => [a.action_name, a]));
    const matches = order()
      .map((name) => byName.get(name))
      .filter(
        (a) =>
          (!category.value || a.category === category.value) &&
          `${actionLabel(a.action_name)} ${a.action_name}`.toLowerCase().includes(query),
      );
    const pages = Math.ceil(matches.length / pageSize);
    actionPage = Math.max(0, Math.min(actionPage, pages - 1));
    text("pageState", pages ? `${actionPage + 1} / ${pages} 页` : "无结果");
    $("previousKeys").disabled = actionPage === 0;
    $("nextKeys").disabled = actionPage + 1 >= pages;
    $("edit").disabled = !count || !s.key;
    $("edit").setAttribute("aria-pressed", String(editing));
    text("edit", editing ? "结束调整" : "调整顺序");
    put(
      "deckContext",
      `<div>${icon("ship")}<b>${esc(s.ship || s.player)}</b></div>
      <small>${esc(s.seat)} · ${count} 项游戏动作</small>`,
    );
    put(
      "deckStats",
      count
        ? rows([
            ["游戏分类", counts.size],
            ["支持保持", actions.filter((a) => a.holdable && !isProtected(a.action_name)).length],
            [
              "需核对标识",
              actions.filter((a) => !labels.has(a.action_name) && !isProtected(a.action_name)).length,
            ],
            ["仅游戏内操作", actions.filter((a) => isProtected(a.action_name)).length],
          ])
        : "",
    );
    text("deckHint", deckHint(count));
    const visible = matches.slice(actionPage * pageSize, (actionPage + 1) * pageSize);
    put(
      "keys",
      visible.map((a) => actionKey(s, a)).join("") ||
        `<p>${count ? "未找到匹配动作，请修改搜索内容或分类。" : "暂无游戏动作"}</p>`,
    );
  }
  function closeReview() {
    if (!review && !actionReview.open) return;
    review = null;
    actionReview.close();
    text("reviewName", "");
    text("reviewDetail", "");
  }
  actionReview.oncancel = closeReview;
  $("cancelAction").onclick = closeReview;
  $("approveAction").onclick = (e) => {
    const choice = review;
    if (!e.isTrusted || !actionReview.open || !choice) return;
    closeReview();
    if (choice.owner === session && choice.epoch === epoch && current === "deck")
      sendAction(choice.name, choice.hold);
  };
  $("station").addEventListener("click", (e) => {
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
    if (!labels.has(name)) {
      const item = actions.find((a) => a.action_name === name);
      review = { name, hold, epoch, owner: session };
      text("reviewName", name);
      text("reviewDetail", `${item.category} · ${hold ? "保持 0.8 秒" : "单次"}`);
      actionReview.showModal();
      return;
    }
    sendAction(name, hold);
  });
  async function sendAction(name, hold) {
    if (!can(name, hold)) return;
    pending = true;
    const target = session;
    nextReady = performance.now() + Math.max(hold, 200);
    deck(session.state);
    try {
      const status = await invoke("trigger", { name, hold, epoch });
      if (session !== target) return;
      const result = statuses[status] || "未知回执";
      notice(result);
    } catch (err) {
      notice(String(err));
    } finally {
      pending = false;
      render();
    }
  }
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
    // Use the available lane width for both samples and pointer coordinates.
    const width = Math.max(220, $("trend").clientWidth);
    const height = Math.max(112, Math.min(210, Math.round(innerHeight * 0.16)));
    const baseline = height - 31;
    const left = Math.min(width / 3, Math.max(38, 10 + fmt(upper).length * 8));
    const right = width - 12;
    const x = (p) => left + ((right - left) * (p.time - start)) / span,
      y = (p) => baseline - ((baseline - 14) * (p[key] - lower)) / (upper - lower);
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
      `<svg class="plot" viewBox="0 0 ${width} ${height}" role="img" aria-label="历史采样，数值见下表">
         <path stroke="#304659" d="M${left} 14H${right}M${left} ${(baseline + 14) / 2}H${right}M${left} ${baseline}H${right}"/>
         <g fill="currentColor"><text y="18">${fmt(upper)}</text><text y="${baseline + 4}">${fmt(lower)}</text>
           <text x="${left}" y="${height - 7}">${local(start)}</text><text x="${right}" y="${height - 7}" text-anchor="end">${local(data.at(-1).time)}</text></g>
         <path d="${path}" fill="none" stroke="var(--series)" stroke-width="2"/>
         <circle cx="${x(latest)}" cy="${y(latest)}" r="4" fill="var(--series)"/><path class="cross" stroke="currentColor"/>
       </svg><output>${local(latest.time)} · ${fmt(latest[key], key === "hull" ? "%" : "")}</output><details ${open ? "open" : ""}><summary>采样表</summary><div class="samples">${rows(
         data
           .slice()
           .reverse()
           .map((p) => [local(p.time), fmt(p[key], "", 1)]),
       )}</div></details>`,
    );
    const plot = $("trend").querySelector("svg");
    plot.onpointermove = (e) => {
      const box = plot.getBoundingClientRect(),
        pos = (width * (e.clientX - box.left)) / box.width;
      const p = data.reduce((a, b) => (Math.abs(x(a) - pos) < Math.abs(x(b) - pos) ? a : b));
      plot.querySelector(".cross").setAttribute("d", `M${x(p)} 14V${baseline}`);
      $("trend").querySelector("output").textContent = local(p.time) + " · " + fmt(p[key], "", 1);
    };
    plot.onpointerleave = () => {
      plot.querySelector(".cross").removeAttribute("d");
      $("trend").querySelector("output").textContent =
        `${local(latest.time)} · ${fmt(latest[key], key === "hull" ? "%" : "")}`;
    };
  }
  function eventText(event) {
    // New native receipts store the SDK identifier. Older recordings already use labels.
    if (event.kind !== "操控") return event.text;
    return event.text.replace(/^[!-~]+(?= · )/, actionLabel);
  }
  function events(list, dropped) {
    put(
      "events",
      `<div class="feed">${list.map((e) => `<div><small>${local(e.time)}　${esc(e.kind)}</small>${esc(eventText(e))}</div>`).join("") || "<p>暂无事件</p>"}</div>` +
        (dropped ? `<p>较早的 ${dropped} 条记录已移出</p>` : ""),
    );
  }
  function setupReplay() {
    const select = $("records");
    select.hidden = !invoke;
    if (invoke)
      invoke("archive", { mode: "read" })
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
            ["时间", local(point.time), "clock"],
            ["速度", fmt(point.speed, " m/s"), "engines"],
            // Older recordings may still contain the SDK's in-space placeholder.
            ["雷达高度", fmt(Vega.altitudeMeters(point.radar), " m", 1), "radar"],
            ["垂直速度", fmt(point.vertical, " m/s", 1), "vertical"],
            ["起落架", gearText[point.gear], "gear"],
            ["接地状态", yes(point.landed, "已接地", "未接地"), "ship"],
            ["海拔", fmt(Vega.altitudeMeters(point.altitude), " m"), "altitude"],
            ["护盾", pct(point.shield), "combat"],
            ["过载", fmt(point.g, " G", 1), "gravity_generators"],
            ["告警", point.alarms.join(" · "), "impact"],
          ])
        : "暂无采样",
    );
    put(
      "stats",
      rows([
        ["有效连接", clock(a.online), "signal"],
        ["飞行时长", clock(a.flight), "clock"],
        ["积分航程", a.distance == null ? null : fmt(a.distance / 1000, " km", 2), "navigate"],
        ["最大速度", fmt(a.maxSpeed, " m/s"), "engines"],
        ["峰值过载", fmt(a.peak, " G", 1), "gravity_generators"],
        ["氢燃料消耗", fmt(a.hydrogen, " 个百分点", 2), "hydrogen"],
        ["量子燃料消耗", fmt(a.quantum, " 个百分点", 2), "drive"],
        ["导弹告警", a.missiles, "missile"],
        ["诱饵弹消耗", a.decoy, "decoy"],
        ["噪声场消耗", a.noise, "noise"],
        ["UEC 变化", a.uec, "credits"],
      ]) +
        `<details ${$("stats").querySelector("details")?.open ? "open" : ""}><summary>最近航段 · 起始时间 / 时长</summary>${rows((a.legs || []).map((leg) => [local(leg.time), clock(leg.seconds)]))}</details>`,
    );
    chart(r.history, "speed");
    events(r.log, r.dropped);
  }
  function render() {
    if (suspended) return;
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
    const mode =
      s.mode ||
      [null, "步行", "舱外活动", "就座"][s.movement] ||
      [null, "主菜单", "加载中", "游戏中"][s.game];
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
    outputs();
  }
  function snapshot() {
    const { history, log, stats, dropped, incident = [] } = session;
    return { id: recording, simulated: false, history, log, stats, dropped, incident };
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
      nextReady = 0;
      shareUI("");
      devices?.reset();
      recording = false;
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
      } catch (err) {
        $("result").textContent = String(err);
      }
    };
    $("url").onclick = () => $("url").select();
    $("quit").onclick = () => invoke("quit").catch((err) => notice(String(err)));
    async function archive(mode) {
      const owner = session;
      $("record").disabled = $("purge").disabled = true;
      try {
        await invoke("archive", { mode });
        if (owner !== session) return;
        recording = mode === "start";
        if (mode === "clear") {
          saved = [];
          replay = null;
          current = "";
          $("result").textContent = "本机记录已清空";
        }
      } catch (err) {
        $("result").textContent = String(err);
      } finally {
        archiveRevision++;
        $("record").checked = recording;
        $("purge").disabled = false;
        render();
      }
    }
    $("record").onchange = () => archive($("record").checked ? "start" : "stop");
    $("purge").onclick = () => {
      if (confirm("停止记录并永久清空本机黑匣子？")) archive("clear");
    };
  }
  function schedule(owner, delay) {
    if (suspended || reading === owner) return;
    clearTimeout(scheduled);
    scheduled = setTimeout(() => {
      if (owner === session && !suspended) update(owner);
    }, delay);
  }
  async function update(owner) {
    reading = owner;
    const started = visibility,
      previous = session.state,
      oldStatus = status,
      oldArmed = armed;
    let boundary = false;
    try {
      if (swapping) return;
      if (source === "live") {
        const localOpen = sharing, lanOpen = devices.active, archiveAtRead = archiveRevision;
        const batch = await invoke("frames");
        if (swapping || session !== owner) return;
        if (!batch) throw Error("missing link");
        // Never apply an IPC reply that was frozen with the WebView. Keep only
        // one-shot notifications and the roster (valid for exactly one epoch).
        if (batch.credential) owner.credential = batch.credential;
        if (batch.error) owner.error = batch.error;
        if (batch.actions) owner.roster = { epoch: batch.epoch, actions: batch.actions };
        if (suspended || started !== visibility) return;
        if (owner.roster?.epoch === batch.epoch) batch.actions = owner.roster?.actions;
        batch.credential = owner.credential;
        batch.error = owner.error;
        owner.credential = owner.error = owner.roster = null;
        boundary = session.generation !== batch.generation || epoch !== batch.epoch || batch.dropped > 0;
        session.generation = batch.generation;
        const listState = updateActions(batch, epoch !== batch.epoch || status !== batch.status);
        boundary ||= linkInfo?.list_state !== listState;
        epoch = batch.epoch;
        armed = batch.armed === true;
        linkInfo = {
          list_state: listState,
          received: batch.received,
          age_ms: batch.age_ms,
          retry_ms: batch.retry_ms,
          action_state: batch.action_state,
        };
        status = batch.status;
        if (!batch.snapshot || (status === "connected" && batch.snapshot.state.time == null)) throw Error("missing snapshot");
        Object.assign(session, batch.snapshot);
        if (archiveRevision === archiveAtRead && !$("purge").disabled)
          recording = $("record").checked = !!batch.recording;
        if (localOpen && !batch.sharing) shareUI("");
        if (lanOpen && !batch.lan) devices.reset();
        if (batch.error) notice(batch.error);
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
    } catch {
      if (owner !== session || suspended || started !== visibility || swapping) return;
      if (source === "mirror") {
        session = new Session();
        replay = null;
        voiceId = 0;
      } else session.disconnect();
      status = "lost";
      closeReview();
      armed = false;
      actions = [];
      render();
    } finally {
      if (reading === owner) reading = null;
      // Native reads already wait for data (or a bounded status heartbeat), with one read in flight.
      if (source === "mirror") schedule(session, status === "connected" ? 100 : 250);
      else if (source === "live" && owner === session)
        schedule(owner, swapping || status !== "connected" ? 75 : 0);
    }
  }
  const devices = invoke
    ? Lan.host(invoke, views, () => { if (!swapping) render(); }, () => suspended)
    : null;
  if (remote) {
    $("platform").textContent =
      "局域网只读副屏 · 仅显示实时数据。可将本页添加到主屏幕，停止共享后需重新配对。";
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
    visibilityChanged();
    openLink();
    switchTo({ mode: "startup" });
  }
  if (token) schedule(session, 0);
})();
