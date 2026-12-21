"use strict";
// The desktop owns admission and revocation. Browser clients have no command channel.
const Lan = (() => {
  const $ = (id) => document.getElementById(id);
  function draw(rows) {
    const canvas = $("lanQr"),
      scale = 7;
    canvas.width = canvas.height = (rows.length + 8) * scale;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "white";
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.fillStyle = "#02111f";
    rows.forEach((row, y) =>
      Array.from(row).forEach((cell, x) => {
        if (cell === "1") ctx.fillRect((x + 4) * scale, (y + 4) * scale, scale, scale);
      }),
    );
  }
  function host(invoke, views, changed) {
    const modal = $("devices"),
      network = $("lanAddress");
    let active = null,
      busy = false,
      publishing = false,
      lastList = "",
      polling = false,
      serial = 0;
    const message = (s) => ($("lanResult").textContent = String(s));
    const updateStart = () => {
      $("lanStart").disabled = busy || !network.value || !$("lanConfirm").checked;
    };
    const names = { resume: "记住本屏上次选择", follow: "跟随场景", ...views };
    delete names.deck;
    delete names.log;
    function roster(devices) {
      $("deviceCount").textContent = `${devices.length} / 8`;
      const signature = devices.map((d) => d.id + ":" + d.revision).join(",");
      if (signature !== lastList) {
        lastList = signature;
        const list = $("deviceList");
        const selections = new Map(
          Array.from(list.children, (row) => [
            row.dataset.device + ":" + row.dataset.revision,
            row.querySelector("select").value,
          ]),
        );
        list.replaceChildren();
        if (!devices.length) list.textContent = "等待第一台设备扫码…";
        for (const slot of devices) {
          const row = document.createElement("article");
          row.dataset.device = slot.id;
          const title = document.createElement("b"),
            selector = document.createElement("select");
          selector.setAttribute("aria-label", "分配工作站");
          for (const [k, v] of Object.entries(names)) selector.add(new Option(v, k));
          row.dataset.revision = String(slot.revision);
          selector.value = selections.get(slot.id + ":" + slot.revision) ?? slot.panel;
          const apply = document.createElement("button"),
            remove = document.createElement("button");
          apply.textContent = slot.approved ? "切换" : "允许";
          apply.className = "lanPrimary";
          apply.onclick = () => manage(slot.approved ? "assign" : "approve", slot.id, selector.value);
          remove.textContent = slot.approved ? "撤销" : "拒绝";
          remove.onclick = () => manage("remove", slot.id);
          row.append(title, selector, apply, remove);
          list.append(row);
        }
      }
      for (const [i, slot] of devices.entries()) {
        const title = $("deviceList").children[i].querySelector("b");
        title.textContent = slot.approved
          ? `${slot.label} ${slot.proof} · ${slot.online ? "在线" : "离线"}`
          : `${slot.label} · 请核对 ${slot.proof}`;
        title.className = slot.approved ? "good" : "amber";
      }
    }
    function clearCode() {
      $("lanInvite").hidden = true;
      $("lanCode").textContent = "";
      $("lanQr").width = 0;
    }
    function display(info) {
      const was = active;
      active = info?.id || null;
      $("lanSetup").hidden = !!active;
      $("lanRunning").hidden = !active;
      $("manageDevices").textContent = active ? "设备管理 · 共享中" : "设备管理 · 局域网副屏";
      if (info) {
        const local = info.origin.startsWith("https://127.0.0.1:");
        $("lanScope").textContent = local ? "仅本机自检 · 不可跨设备" : "局域网 · 仅限同网段";
        $("lanOrigin").textContent = info.origin;
        $("lanFingerprint").textContent = info.fingerprint;
        $("lanExport").hidden = local;
        if (info.invite) {
          draw(info.invite.qr);
          $("lanCode").textContent = info.invite.code;
          $("lanInvite").hidden = false;
        }
        if (!info.remaining) clearCode();
        $("lanTtl").textContent = info.remaining ? `剩余 ${info.remaining} 秒` : "已使用或已失效";
        $("lanNew").disabled = info.devices.length >= 8;
        roster(info.devices);
      } else {
        clearCode();
        $("lanConfirm").checked = false;
        network.value = "";
        $("deviceList").replaceChildren();
        lastList = "";
        $("lanOrigin").textContent = "";
        $("lanFingerprint").textContent = "";
      }
      if (was !== active) changed();
    }
    async function run(fn) {
      if (busy) return;
      serial++;
      busy = true;
      message("");
      updateStart();
      try {
        await fn();
      } catch (e) {
        message(e);
      } finally {
        busy = false;
        updateStart();
      }
    }
    function manage(action, device = null, panel = null) {
      return run(async () => {
        const id = active;
        const info = await invoke("lan_manage", { id, action, device, panel });
        if (id === active) display(info);
      });
    }
    async function refresh() {
      if (!modal.open || !active || busy || polling) return;
      polling = true;
      const id = active,
        before = serial;
      try {
        const info = await invoke("lan_manage", { id, action: "status", device: null, panel: null });
        if (before === serial && !busy && id === active && modal.open) display(info);
      } catch (e) {
        if (active === id) message(e);
      } finally {
        polling = false;
      }
    }
    let interval;
    $("manageDevices").onclick = () => {
      $("preferences").close();
      modal.showModal();
      message("");
      updateStart();
      if (active) manage("details");
      interval = setInterval(refresh, 1000);
    };
    $("devicesClose").onclick = () => {
      if (!busy) modal.close();
    };
    modal.oncancel = (e) => {
      if (busy) e.preventDefault();
    };
    modal.onclose = () => {
      clearInterval(interval);
      clearCode();
      $("lanConfirm").checked = false;
    };
    network.onchange = $("lanConfirm").onchange = updateStart;
    $("lanScan").onclick = () =>
      run(async () => {
        const addresses = await invoke("lan_addresses");
        while (network.options.length > 2) network.remove(2);
        addresses.forEach((ip) => network.add(new Option(ip, ip)));
        network.value = addresses.length === 1 ? addresses[0] : "";
        $("lanConfirm").checked = false;
        if (!addresses.length) message("未找到可用的私网 IPv4 地址。请检查电脑的有线或无线网络。");
      });
    $("lanStart").onclick = () =>
      run(async () => {
        const info = await invoke("lan_start", { address: network.value, confirmed: $("lanConfirm").checked });
        lastList = "initial";
        display(info);
      });
    $("lanStop").onclick = () => manage("stop");
    $("lanNew").onclick = () => manage("invite");
    $("lanExport").onclick = () =>
      run(async () => {
        message(`已导出公开证书：下载 / ${await invoke("lan_export", { id: active })}`);
      });
    return {
      get active() {
        return !!active;
      },
      reset() {
        if (active) display(null);
      },
      async publish(snapshot) {
        if (!active || publishing) return;
        const id = active;
        publishing = true;
        try {
          await invoke("lan_publish", { id, snapshot: JSON.stringify(snapshot) });
        } catch (e) {
          if (active === id) message(e);
        } finally {
          publishing = false;
        }
      },
    };
  }

  function join({ accept, clear, assign }) {
    const modal = $("join");
    let stream,
      deadline,
      retry,
      revision = "",
      connected = false,
      paused = false;
    function show(description, proof = "", form = false) {
      $("joinText").textContent = description;
      $("joinProof").textContent = proof;
      $("joinForm").hidden = !form;
      if (!modal.open) modal.showModal();
    }
    modal.oncancel = (e) => e.preventDefault();
    function wipe() {
      clearTimeout(deadline);
      connected = false;
      clear();
    }
    function end() {
      stream?.close();
      stream = null;
      clearTimeout(retry);
      retry = null;
      wipe();
    }
    function reconnect() {
      end();
      if (paused) return;
      show("副屏连接已中断，正在重新连接电脑…");
      retry = setTimeout(listen, 1800);
    }
    // A network change may leave the previous stream nominally open. Do not display its old readings.
    window.addEventListener("offline", () => {
      if (stream) reconnect();
    });
    window.addEventListener("online", () => {
      if (retry) listen();
    });
    function listen() {
      if (paused) return;
      clearTimeout(retry);
      retry = null;
      stream?.close();
      const current = new EventSource("/live");
      stream = current;
      clearTimeout(deadline);
      deadline = setTimeout(reconnect, 7000);
      current.addEventListener("access", (e) => {
        if (current !== stream) return;
        const slot = JSON.parse(e.data);
        clearTimeout(deadline);
        deadline = setTimeout(reconnect, slot.approved ? 4000 : 121000);
        if (!slot.approved) {
          show("请在电脑的「设备管理」核对确认码并允许这台设备。", slot.proof);
          return;
        }
        const version = `${slot.id}:${slot.revision}`;
        if (revision !== version) {
          assign(slot.panel);
          revision = version;
        }
        if (!connected) show("配对成功，正在等待电脑发送仪表数据…");
      });
      current.addEventListener("frame", (e) => {
        if (current !== stream) return;
        try {
          const packet = JSON.parse(e.data);
          if (modal.open) modal.close();
          accept(packet);
          connected = true;
          clearTimeout(deadline);
          deadline = setTimeout(reconnect, 2400);
        } catch {
          reconnect();
        }
      });
      current.addEventListener("stale", () => {
        if (current === stream) reconnect();
      });
      current.addEventListener("denied", () => {
        if (current !== stream) return;
        end();
        show("尚未配对或授权已失效。请扫描电脑上的新二维码，或在下方输入配对码。", "", true);
      });
      current.onerror = () => {
        if (current === stream) reconnect();
      };
    }
    async function claim(value) {
      end();
      show("正在验证一次性邀请…");
      const device = innerWidth < 620 ? "phone" : navigator.maxTouchPoints > 0 ? "tablet" : "browser";
      try {
        const response = await fetch("/pair", {
          method: "POST",
          headers: { "X-Vega-Pair": value, "X-Vega-Device": device },
          cache: "no-store",
          redirect: "error",
          signal: AbortSignal.timeout(6000),
        });
        if (!response.ok) {
          show("配对码错误、已使用或已过期。请在电脑上重新生成。", "", true);
          return;
        }
        listen();
      } catch {
        show("无法连接电脑，请检查网络和证书后重试。", "", true);
      }
    }
    $("joinForm").onsubmit = (e) => {
      e.preventDefault();
      const value = $("joinCode").value;
      $("joinCode").value = "";
      claim(value);
    };
    function start() {
      const invite = location.hash.match(/^#pair=([a-f0-9]{32})$/);
      if (location.hash) history.replaceState(null, "", location.pathname);
      if (invite) claim(invite[1]);
      else {
        show("正在确认副屏授权…");
        listen();
      }
    }
    window.addEventListener("hashchange", () => {
      if (location.hash) start();
    });
    window.addEventListener("pagehide", () => {
      paused = true;
      end();
    });
    window.addEventListener("pageshow", (e) => {
      if (e.persisted) {
        paused = false;
        start();
      }
    });
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) {
        paused = true;
        end();
      } else if (paused) {
        paused = false;
        listen();
      }
    });
    start();
  }
  return { host, join };
})();
