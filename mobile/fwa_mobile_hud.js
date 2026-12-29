/* wifi-booster v2.0 Zero-PC Mobile FWA Signal Score HUD (Default EN + 中文 toggle)
 * Runs same-origin directly inside http://192.168.8.1 on iOS Safari / Android Chrome!
 */
(function () {
  if (document.getElementById("wb-hud-root")) {
    document.getElementById("wb-hud-root").remove();
    return;
  }
  const sid = sessionStorage.getItem("sessionId") || "";
  if (!sid) {
    alert("Please log in to your router admin page (http://192.168.8.1) first, then tap this bookmark again.\n请先登录路由器后台 (http://192.168.8.1)，再点一次此书签！");
    return;
  }

  const cgi = (cmd) =>
    fetch("/cgi-bin/http.cgi", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ cmd, method: "GET", sessionId: sid, language: "en" })
    }).then((r) => r.json());

  const num = (v) => {
    const s = String(v ?? "").replace(/[^0-9\-]/g, "");
    return s && s !== "-" ? parseInt(s, 10) : null;
  };
  const lastCsv = (v) => {
    const arr = String(v ?? "").trim().split(",").map((x) => x.trim()).filter(Boolean);
    return arr.length ? parseFloat(arr[arr.length - 1]) : null;
  };

  let lang = localStorage.getItem("wb_lang") || "en";
  let beepOn = false, audioCtx = null, timer = null;
  let hist = [], best = -1, bestName = "Spot", spots = [], compass = {}, curDeg = 0, lastSnap = null;
  const DIRS = [0, 45, 90, 135, 180, 225, 270, 315];

  const col = (s) => (s >= 80 ? "#22c55e" : s >= 65 ? "#38bdf8" : s >= 50 ? "#f59e0b" : "#ef4444");
  const beep = (sc) => {
    if (!beepOn) return;
    try {
      audioCtx = audioCtx || new (window.AudioContext || window.webkitAudioContext)();
      if (audioCtx.state === "suspended") audioCtx.resume();
      const o = audioCtx.createOscillator(), g = audioCtx.createGain();
      o.frequency.value = Math.max(320, Math.min(1800, 320 + sc * 14));
      g.gain.setValueAtTime(0.08, audioCtx.currentTime);
      g.gain.exponentialRampToValueAtTime(0.001, audioCtx.currentTime + 0.11);
      o.connect(g); g.connect(audioCtx.destination);
      o.start(); o.stop(audioCtx.currentTime + 0.12);
    } catch {}
  };

  const root = document.createElement("div");
  root.id = "wb-hud-root";
  root.style.cssText =
    "position:fixed;inset:0;z-index:999999;background:#070c18;color:#f8fafc;overflow:auto;padding:12px;font-family:-apple-system,BlinkMacSystemFont,'PingFang SC','Microsoft YaHei',sans-serif;line-height:1.45;";
  root.innerHTML = `
    <div style="max-width:520px;margin:0 auto;">
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:10px;gap:6px;">
        <div style="font-size:17px;font-weight:900;">wifi-booster <span style="color:#38bdf8" id="wb-sub">FWA Score</span></div>
        <div style="display:flex;gap:6px;">
          <button id="wb-lang" style="background:#1e293b;color:#38bdf8;border:1px solid #38bdf8;border-radius:999px;padding:5px 10px;font-size:12px;font-weight:700;">中文</button>
          <button id="wb-close" style="background:#1e293b;color:#fff;border:1px solid #334155;border-radius:8px;padding:5px 11px;font-size:12px;font-weight:700;">Close</button>
        </div>
      </div>
      <div id="wb-verdict" style="padding:13px;border-radius:14px;background:#11192d;border:2px solid #38bdf8;margin-bottom:10px;font-weight:800;font-size:15px;text-align:center;">⏳ Stabilizing...</div>
      <div id="wb-warn"></div>
      <div style="background:#11192d;border:1px solid #253459;border-radius:16px;padding:14px;margin-bottom:10px;text-align:center;">
        <div id="wb-score" style="font-size:64px;font-weight:900;line-height:1;">--</div>
        <div id="wb-grade" style="font-size:15px;font-weight:800;margin-top:4px;">--</div>
        <div id="wb-smooth" style="font-size:12px;color:#94a3b8;margin-top:4px;"></div>
        <div style="display:flex;justify-content:center;gap:8px;margin-top:12px;flex-wrap:wrap;">
          <button id="wb-mark" style="background:#16a34a;color:#fff;border:none;border-radius:10px;padding:9px 14px;font-size:14px;font-weight:700;">📍 Save Spot</button>
          <button id="wb-beep" style="background:#18233d;color:#fff;border:1px solid #334155;border-radius:10px;padding:9px 14px;font-size:14px;font-weight:700;">🔇 Beep: Off</button>
        </div>
      </div>
      <div style="background:#11192d;border:1px solid #253459;border-radius:14px;padding:12px;margin-bottom:10px;">
        <div id="wb-dir-title" style="font-weight:800;font-size:13px;margin-bottom:6px;">🧭 360° Orientation Score (Rotate 45°, wait 6s, tap)</div>
        <div id="wb-dirs" style="display:grid;grid-template-columns:repeat(4,1fr);gap:6px;"></div>
      </div>
      <div style="background:#11192d;border:1px solid #253459;border-radius:14px;padding:12px;margin-bottom:10px;">
        <div id="wb-sp-title" style="font-weight:800;font-size:13px;margin-bottom:6px;">🏆 Saved Spots (Ranked by Score)</div>
        <div id="wb-spots" style="font-size:12px;color:#94a3b8;">--</div>
      </div>
      <details style="background:#11192d;border:1px solid #253459;border-radius:14px;padding:10px 12px;">
        <summary id="wb-tech-lbl" style="font-size:13px;font-weight:700;color:#94a3b8;cursor:pointer;">🔬 Technical Details (RF / Temp / IPv6)</summary>
        <div id="wb-tech" style="font-size:12px;color:#cbd5e1;margin-top:8px;">--</div>
      </details>
    </div>`;
  document.body.appendChild(root);

  const renderUiText = () => {
    const zh = lang === "zh";
    document.getElementById("wb-lang").textContent = zh ? "EN" : "中文";
    document.getElementById("wb-sub").textContent = zh ? "FWA 分数寻位" : "FWA Score";
    document.getElementById("wb-close").textContent = zh ? "关闭" : "Close";
    document.getElementById("wb-mark").textContent = zh ? "📍 记录此位置" : "📍 Save Spot";
    document.getElementById("wb-beep").textContent = beepOn ? (zh ? "🔊 听声: 开" : "🔊 Beep: On") : (zh ? "🔇 听声: 关" : "🔇 Beep: Off");
    document.getElementById("wb-dir-title").textContent = zh ? "🧭 360° 朝向打分（顺时针转 45° 停 6 秒点一格）" : "🧭 360° Orientation Score (Rotate 45°, wait 6s, tap)";
    document.getElementById("wb-sp-title").textContent = zh ? "🏆 位置分数排行榜" : "🏆 Saved Spots (Ranked by Score)";
    document.getElementById("wb-tech-lbl").textContent = zh ? "🔬 查看底层参数（射频 / 温度 / IPv6）" : "🔬 Technical Details (RF / Temp / IPv6)";
    renderDirs();
    renderSpots();
    if (lastSnap) drawSnap(lastSnap);
  };

  const renderDirs = () => {
    const zh = lang === "zh";
    let bDeg = null, bSc = -1;
    Object.entries(compass).forEach(([d, v]) => { if (v > bSc) { bSc = v; bDeg = Number(d); } });
    document.getElementById("wb-dirs").innerHTML = DIRS.map((d) => {
      const v = compass[d];
      const bg = v != null ? col(v) : "#18233d";
      const br = d === curDeg ? "2px solid #fff" : "1px solid #334155";
      return `<button data-deg="${d}" style="background:${bg};color:#fff;border:${br};border-radius:8px;padding:8px 4px;font-size:12px;font-weight:800;">${d === bDeg ? "👑" : ""}${d}°<br/>${v != null ? v : (zh ? "点记" : "Tap")}</button>`;
    }).join("");
    document.querySelectorAll("#wb-dirs button").forEach((btn) => {
      btn.onclick = () => {
        curDeg = Number(btn.dataset.deg);
        if (hist.length) {
          const r5 = hist.slice(-5);
          compass[curDeg] = Math.round(r5.reduce((a, x) => a + x.score, 0) / r5.length);
        }
        renderDirs();
      };
    });
  };

  const renderSpots = () => {
    const zh = lang === "zh";
    if (!spots.length) {
      document.getElementById("wb-spots").textContent = zh ? "停稳 6 秒后点「📍 记录此位置」对比分数" : "Wait 6s then tap '📍 Save Spot' to rank locations.";
      return;
    }
    document.getElementById("wb-spots").innerHTML = spots.map((s, i) =>
      `<div style="padding:6px 0;border-bottom:1px solid #253459;color:#f8fafc;display:flex;justify-content:space-between;"><span><strong>${i === 0 ? "👑 #1" : "#" + (i + 1)}</strong> ${s.name}</span><strong style="color:${col(s.score)};font-size:15px;">${s.score}/100</strong></div>`
    ).join("");
  };

  document.getElementById("wb-lang").onclick = () => { lang = lang === "en" ? "zh" : "en"; localStorage.setItem("wb_lang", lang); renderUiText(); };
  document.getElementById("wb-close").onclick = () => { clearInterval(timer); root.remove(); };
  document.getElementById("wb-beep").onclick = () => { beepOn = !beepOn; renderUiText(); if (beepOn) beep(75); };
  document.getElementById("wb-mark").onclick = () => {
    if (!hist.length) return;
    const zh = lang === "zh";
    const name = prompt(zh ? "给当前位置起个名字：" : "Name this spot:", (zh ? "窗位 " : "Spot ") + (spots.length + 1));
    if (!name) return;
    const r5 = hist.slice(-5);
    const sm = Math.round(r5.reduce((a, x) => a + x.score, 0) / r5.length);
    spots.push({ name: `${name} · ${curDeg}°`, score: sm });
    spots.sort((a, b) => b.score - a.score);
    renderSpots();
  };

  const drawSnap = (x) => {
    const zh = lang === "zh";
    const topBest = Math.max(best, spots.length ? spots[0].score : -1);
    const topName = (spots.length && spots[0].score >= best) ? spots[0].name : bestName;
    const vEl = document.getElementById("wb-verdict");
    if (hist.length < 3) {
      vEl.style.borderColor = "#38bdf8";
      vEl.textContent = zh ? `⏳ 稳定采集中 (${hist.length}/3)... 请保持不动 4 秒` : `⏳ Hold still (${hist.length}/3)... stabilizing score`;
    } else if (x.v6Blackhole) {
      vEl.style.borderColor = "#ef4444";
      vEl.textContent = zh ? "🚨 发现 IPv6 黑洞 — 请在移动网络配置断开重连" : "🚨 IPv6 Blackhole — Reconnect mobile data in router";
    } else if (x.sm >= topBest - 2 && x.sm >= 74) {
      vEl.style.borderColor = "#22c55e";
      vEl.textContent = zh ? `🏆 当前就是目前最佳！（${x.sm} / 100 分）` : `🏆 BEST SPOT SO FAR! (Score ${x.sm}/100)`;
    } else if (topBest - x.sm >= 8) {
      vEl.style.borderColor = "#f59e0b";
      vEl.textContent = zh ? `⬇️ 比最高低 -${topBest - x.sm} 分 — 退回「${topName} (${topBest}分)」` : `⬇️ WORSE (-${topBest - x.sm}) — Go back to ${topName} (${topBest})`;
    } else {
      vEl.style.borderColor = "#38bdf8";
      vEl.textContent = zh ? `🔎 当前 ${x.sm} 分（最高 ${topBest} 分）— 可继续挪窗或转 45°` : `🔎 Score ${x.sm}/100 (Best: ${topBest}) — Try another spot/angle`;
    }

    const warns = [];
    if (x.v6Blackhole) warns.push(zh ? "🚨 IPv6 黑洞：WAN 仅 fe80::，请断开重连移动网络" : "🚨 IPv6 Blackhole: WAN is fe80:: only — reconnect mobile data");
    if (x.temp !== null && x.temp >= 75) warns.push(zh ? `🔥 机身温度 ${x.temp}°C 偏高，避免阳光直晒` : `🔥 Warm (${x.temp}°C) — avoid direct sunlight & keep vents clear`);
    if (x.flips >= 2) warns.push(zh ? `⚠️ 30s 内小区跳变 ${x.flips} 次（乒乓切换）` : `⚠️ Ping-pong handover (${x.flips} cell flips in 30s)`);
    document.getElementById("wb-warn").innerHTML = warns.map((w) => `<div style="background:rgba(239,68,68,.18);border:1px solid #ef4444;color:#fecaca;padding:8px 10px;border-radius:10px;margin-bottom:8px;font-size:12px;">${w}</div>`).join("");

    const se = document.getElementById("wb-score"); se.textContent = x.sc; se.style.color = col(x.sc);
    document.getElementById("wb-grade").textContent = x.sc >= 82 ? (zh ? "极佳" : "Excellent") : x.sc >= 68 ? (zh ? "良好" : "Good") : x.sc >= 50 ? (zh ? "一般" : "Fair") : (zh ? "较差" : "Weak");
    document.getElementById("wb-smooth").textContent = zh ? `5次均分: ${x.sm} | 最高: ${topBest}` : `5-sample avg: ${x.sm} | Best: ${topBest}`;
    document.getElementById("wb-tech").innerHTML =
      `${x.mode} ${x.band} (${x.bw}MHz) · PCI ${x.pci}<br/>RSRP: ${x.rsrp ?? "-"} dBm · SINR: ${x.sinr ?? "-"} dB · Rank: ${x.rank ?? "-"} · BLER: ${x.bler ?? "-"}%<br/>Co-Ch Gap: ${x.gap ?? "-"} dB · Temp: ${x.temp ?? "-"}°C · CPU: ${x.cpu ?? "-"}%`;
  };

  let pciWin = [];
  const poll = async () => {
    try {
      const [net, nb, r133, cpuR, tmpR] = await Promise.all([cgi(205), cgi(282), cgi(133), cgi(1015), cgi(1016)]);
      if (!net.success) throw new Error("Session expired");
      const mode = String(net.network_type_str || ""), is5g = mode.toUpperCase().includes("5G") || !!net.RSRP_5G;
      const bw = num(is5g ? net.bandwidth_5g : net.bandwidth) || (is5g ? 40 : 20);
      const rsrp = num(is5g ? net.RSRP_5G : net.RSRP), sinr = num(is5g ? net.SINR_5G : net.SINR);
      const rank = num(is5g ? net.rank_5g : net.rank_4g), bler = num(is5g ? net.bler_5g : net.bler_4g);
      const pci = String((is5g ? net.PCI_5G : net.PCI) || ""), freq = String((is5g ? net.FREQ_5G : net.FREQ) || "");
      const band = (is5g ? "n" + (net.currentband_5g || "") : "B" + (net.currentband || ""));
      let strongCo = null;
      String((is5g ? nb.nr_info : nb.lte_info) || "").split(";").forEach((e) => {
        const p = e.split(",");
        if (p.length >= 3 && p[0].trim() === freq) {
          const nr = num(p[2]);
          if (nr !== null && (strongCo === null || nr > strongCo)) strongCo = nr;
        }
      });
      const gap = (rsrp !== null && strongCo !== null) ? rsrp - strongCo : null;
      const temp = tmpR.success ? lastCsv(tmpR.graph_temperature) : null;
      const cpu = cpuR.success ? lastCsv(cpuR.graph_usage_rate) : null;
      const wanV6 = String(r133.wan_ipv6_ip || ""), v6Blackhole = !!r133.wan_ipv6_dns && (!wanV6 || wanV6.toLowerCase().startsWith("fe80:"));

      const now = Date.now();
      if (pci) pciWin.push([now, pci]);
      pciWin = pciWin.filter((x) => now - x[0] <= 30000);
      let flips = 0;
      for (let i = 1; i < pciWin.length; i++) if (pciWin[i][1] !== pciWin[i - 1][1]) flips++;

      let sc = (is5g ? (bw >= 80 ? 17 : 13) : 8);
      if (rsrp !== null) sc += Math.max(0, Math.min(22, ((rsrp + 112) / 40) * 22));
      if (sinr !== null) sc += Math.max(0, Math.min(28, (sinr / 22) * 28));
      sc += 3 + (rank >= 4 ? 10 : rank >= 2 ? 8 : rank === 1 ? 2.5 : 5);
      sc += bler !== null ? Math.max(0, Math.min(7, (1 - bler / 10) * 7)) : 4;
      sc += gap !== null ? Math.max(0, Math.min(5, (gap / 12) * 5)) : 5;
      sc += Math.max(0, 5 - flips * 1.5);
      if (temp !== null && temp >= 82) sc -= (temp >= 85 ? 6 : 3);
      sc = Math.max(0, Math.min(100, Math.round(sc)));

      hist.push({ score: sc });
      if (hist.length > 20) hist.shift();
      const r5 = hist.slice(-5);
      const sm = Math.round(r5.reduce((a, x) => a + x.score, 0) / r5.length);
      if (hist.length >= 3 && sm > best) { best = sm; bestName = `Prev (${curDeg}°)`; }
      beep(sc);

      lastSnap = { sc, sm, mode, band, bw, pci, rsrp, sinr, rank, bler, gap, temp, cpu, v6Blackhole, flips };
      drawSnap(lastSnap);
    } catch (e) {
      document.getElementById("wb-verdict").textContent = "Error: " + e.message;
    }
  };
  renderUiText();
  poll();
  timer = setInterval(poll, 2000);
})();
