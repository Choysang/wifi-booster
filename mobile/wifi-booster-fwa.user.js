// ==UserScript==
// @name         wifi-booster FWA 5G Signal Score Finder
// @namespace    https://github.com/Choysang/wifi-booster
// @version      2.4.0
// @description  Auto-adds a 1-tap floating FWA 0-100 Signal Score Finder button on your 5G/4G CPE router admin page (Zero-CORS, iPhone Safari Userscripts + Android/Desktop).
// @match        http://192.168.8.1/*
// @match        http://192.168.0.1/*
// @match        http://192.168.1.1/*
// @grant        none
// @run-at       document-idle
// ==/UserScript==

(function () {
  "use strict";
  function launchHud() {
/* wifi-booster v2.3 Zero-PC Mobile FWA Signal Score HUD (Default EN + 中文 toggle)
 * 3GPP-256QAM Shannon + EN-DC Anchor + Water-Bucket Caps + Step-Back & Low-E Glass A/B!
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

  const shannonSinr = (s) => {
    if (s === null) return 0.55;
    const c = Math.max(-8, Math.min(26, s));
    const se = Math.min(7.406, Math.log2(1 + Math.pow(10, c / 10)));
    return Math.max(0.05, Math.min(1, Math.pow(se / 7.406, 0.65)));
  };
  const rsrpNorm = (x) => {
    if (x === null) return 0.5;
    if (x <= -115) return 0;
    if (x >= -70) return 1;
    if (x < -95) return 0.25 * ((x + 115) / 20);
    if (x < -78) return 0.25 + 0.62 * ((x + 95) / 17);
    return 0.87 + 0.13 * ((x + 78) / 8);
  };

  let lang = localStorage.getItem("wb_lang") || "en";
  let beepOn = false, audioCtx = null, timer = null;
  let hist = [], best = -1, bestName = "Spot", spots = [], compass = {}, curDeg = 0, lastSnap = null, glassC = null, glassO = null;
  const DIRS = [0, 45, 90, 135, 180, 225, 270, 315];

  const col = (s) => (s >= 80 ? "#22c55e" : s >= 68 ? "#38bdf8" : s >= 52 ? "#f59e0b" : "#ef4444");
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
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;gap:6px;">
        <div style="font-size:17px;font-weight:900;">wifi-booster <span style="color:#38bdf8" id="wb-sub">FWA Score</span></div>
        <div style="display:flex;gap:6px;">
          <button id="wb-lang" style="background:#1e293b;color:#38bdf8;border:1px solid #38bdf8;border-radius:999px;padding:5px 10px;font-size:12px;font-weight:700;">中文</button>
          <button id="wb-close" style="background:#1e293b;color:#fff;border:1px solid #334155;border-radius:8px;padding:5px 11px;font-size:12px;font-weight:700;">Close</button>
        </div>
      </div>
      <div id="wb-guide" style="font-size:11px;color:#94a3b8;background:#11192d;border:1px solid #253459;border-radius:10px;padding:8px 10px;margin-bottom:8px;"></div>
      <div id="wb-verdict" style="padding:13px;border-radius:14px;background:#11192d;border:2px solid #38bdf8;margin-bottom:8px;font-weight:800;font-size:15px;text-align:center;">⏳ Stabilizing...</div>
      <div id="wb-warn"></div>
      <div style="background:#11192d;border:1px solid #253459;border-radius:16px;padding:14px;margin-bottom:10px;text-align:center;">
        <div id="wb-score" style="font-size:64px;font-weight:900;line-height:1;">--</div>
        <div id="wb-grade" style="font-size:15px;font-weight:800;margin-top:4px;">--</div>
        <div id="wb-qoe" style="font-size:12px;color:#e2e8f0;background:#18233d;padding:7px 10px;border-radius:9px;margin-top:6px;">--</div>
        <div id="wb-smooth" style="font-size:12px;color:#94a3b8;margin-top:6px;"></div>
        <div style="display:flex;justify-content:center;gap:6px;margin-top:10px;flex-wrap:wrap;">
          <button id="wb-mark" style="background:#16a34a;color:#fff;border:none;border-radius:10px;padding:8px 12px;font-size:13px;font-weight:700;">📍 Save Spot</button>
          <button id="wb-beep" style="background:#18233d;color:#fff;border:1px solid #334155;border-radius:10px;padding:8px 12px;font-size:13px;font-weight:700;">🔇 Beep: Off</button>
          <button id="wb-step" style="background:#18233d;color:#fff;border:1px solid #334155;border-radius:10px;padding:8px 11px;font-size:13px;font-weight:700;">🚶 6s Step-Back</button>
          <button id="wb-glass" style="background:#18233d;color:#fff;border:1px solid #334155;border-radius:10px;padding:8px 11px;font-size:13px;font-weight:700;">🪟 Low-E Glass</button>
        </div>
        <div id="wb-tool" style="display:none;margin-top:8px;background:#18233d;border:1px solid #253459;border-radius:10px;padding:8px 10px;font-size:12px;text-align:left;color:#cbd5e1;"></div>
      </div>
      <div style="background:#11192d;border:1px solid #253459;border-radius:14px;padding:12px;margin-bottom:10px;">
        <div id="wb-dir-title" style="font-weight:800;font-size:13px;margin-bottom:6px;">🧭 360° Orientation Score</div>
        <div id="wb-dirs" style="display:grid;grid-template-columns:repeat(4,1fr);gap:6px;"></div>
      </div>
      <div style="background:#11192d;border:1px solid #253459;border-radius:14px;padding:12px;margin-bottom:10px;">
        <div id="wb-sp-title" style="font-weight:800;font-size:13px;margin-bottom:6px;">🏆 Saved Spots (Ranked by Score)</div>
        <div id="wb-spots" style="font-size:12px;color:#94a3b8;">--</div>
      </div>
      <details style="background:#11192d;border:1px solid #253459;border-radius:14px;padding:10px 12px;">
        <summary id="wb-tech-lbl" style="font-size:13px;font-weight:700;color:#94a3b8;cursor:pointer;">🔬 What Metrics Mean &amp; RF Details</summary>
        <div id="wb-tech" style="font-size:12px;color:#cbd5e1;margin-top:8px;line-height:1.55;">--</div>
      </details>
    </div>`;
  document.body.appendChild(root);

  const renderUiText = () => {
    const zh = lang === "zh";
    document.getElementById("wb-lang").textContent = zh ? "EN" : "中文";
    document.getElementById("wb-sub").textContent = zh ? "FWA 分数寻位" : "FWA Score";
    document.getElementById("wb-close").textContent = zh ? "关闭" : "Close";
    document.getElementById("wb-guide").innerHTML = zh
      ? "<strong>操作 3 步：</strong>① 竖直放窗边高处（离窗框≥15cm）点「🚶 退后采样」→ ② 顺时针转 45° 找 👑 最高分再左右微移 5cm → ③ 用「🪟 玻璃测试」排雷并记录对比！"
      : "<strong>3 Easy Steps:</strong> ① Place upright near window (≥15cm from metal frame) &amp; tap '🚶 Step-Back' → ② Spin 45° for 👑 angle &amp; micro-shift ±5cm → ③ Check '🪟 Low-E Glass' &amp; Save Spot!";
    document.getElementById("wb-mark").textContent = zh ? "📍 记录此位置" : "📍 Save Spot";
    document.getElementById("wb-beep").textContent = beepOn ? (zh ? "🔊 听声: 开" : "🔊 Beep: On") : (zh ? "🔇 听声: 关" : "🔇 Beep: Off");
    document.getElementById("wb-step").textContent = zh ? "🚶 退后采样" : "🚶 Step-Back";
    document.getElementById("wb-glass").textContent = zh ? "🪟 玻璃测试" : "🪟 Low-E Glass";
    document.getElementById("wb-dir-title").textContent = zh ? "🧭 360° 朝向打分（顺时针转 45° 停 6 秒点一格）" : "🧭 360° Orientation Score (Rotate 45°, wait 6s, tap)";
    document.getElementById("wb-sp-title").textContent = zh ? "🏆 位置分数排行榜" : "🏆 Saved Spots (Ranked by Score)";
    document.getElementById("wb-tech-lbl").textContent = zh ? "🔬 指标白话解释与底层参数" : "🔬 What Metrics Mean & Technical Details";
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
    const tStr = lastSnap ? ` (${lastSnap.enb ? 'gNB' + lastSnap.enb + '/' : ''}PCI ${lastSnap.pci || '-'})` : "";
    spots.push({ name: `${name} · ${curDeg}°${tStr}`, score: sm });
    spots.sort((a, b) => b.score - a.score);
    renderSpots();
  };
  document.getElementById("wb-step").onclick = () => {
    const zh = lang === "zh", box = document.getElementById("wb-tool");
    box.style.display = "block";
    let left = 4;
    box.textContent = zh ? `🚶 请放下手机/路由器并退后 1.5 米 (${left}s)...` : `🚶 Put router down & step 1.5m away (${left}s)...`;
    const iv = setInterval(() => {
      left--;
      if (left > 0) box.textContent = zh ? `🚶 请保持退后 1.5 米 (${left}s)...` : `🚶 Stay 1.5m away (${left}s)...`;
      else {
        clearInterval(iv);
        box.textContent = zh ? "⏳ 正在无遮挡纯净采样 (6s)..." : "⏳ Capturing 3 clean body-free readings (6s)...";
        setTimeout(() => {
          const r3 = hist.slice(-3);
          const av = r3.length ? Math.round(r3.reduce((a, x) => a + x.score, 0) / r3.length) : "--";
          beep(typeof av === "number" ? av : 80);
          box.innerHTML = zh ? `✅ <b>免人体遮挡纯净分：${av}/100</b>（RSRP ${lastSnap?.rsrp ?? '-'} dBm · SINR ${lastSnap?.sinr ?? '-'} dB）` : `✅ <b>Clean Body-Free Score: ${av}/100</b> (RSRP ${lastSnap?.rsrp ?? '-'} dBm · SINR ${lastSnap?.sinr ?? '-'} dB)`;
        }, 6200);
      }
    }, 1000);
  };
  document.getElementById("wb-glass").onclick = () => {
    const zh = lang === "zh", box = document.getElementById("wb-tool");
    box.style.display = "block";
    if (!lastSnap) return;
    if (!glassC) {
      glassC = { rsrp: lastSnap.rsrp, sc: lastSnap.sm };
      box.textContent = zh ? `🪟 已记【关窗】：RSRP ${glassC.rsrp} dBm (${glassC.sc}分)。请打开窗户保持原位停 6 秒后再点一次「🪟 玻璃测试」完成对比！` : `🪟 CLOSED saved: RSRP ${glassC.rsrp} dBm (${glassC.sc}). Open window at same spot, wait 6s, then tap '🪟 Low-E Glass' again!`;
    } else {
      glassO = { rsrp: lastSnap.rsrp, sc: lastSnap.sm };
      const dr = (glassO.rsrp != null && glassC.rsrp != null) ? glassO.rsrp - glassC.rsrp : 0, ds = glassO.sc - glassC.sc;
      box.innerHTML = (dr >= 8 || ds >= 12)
        ? (zh ? `🚨 <b>确诊 Low-E 镀膜玻璃！</b>开窗暴涨 +${dr} dB (+${ds}分)，请换未镀膜窗或用室外 CPE。` : `🚨 <b>Low-E Metallic Glass Confirmed!</b> +${dr} dB (+${ds} pts) when open — try uncoated window or outdoor CPE.`)
        : (zh ? `✅ <b>玻璃透波正常</b>（开窗变化 ${dr >= 0 ? '+' : ''}${dr} dB / ${ds >= 0 ? '+' : ''}${ds}分），可放心关窗摆放。` : `✅ <b>RF-Friendly Glass</b> (${dr >= 0 ? '+' : ''}${dr} dB / ${ds >= 0 ? '+' : ''}${ds} pts) — safe to keep closed.`);
      glassC = null; glassO = null;
    }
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
      vEl.textContent = zh ? "🚨 IPv6 黑洞封顶 (≤54) — 请在后台断开重连移动网络" : "🚨 IPv6 Blackhole Cap (≤54) — Reconnect mobile data";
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
    if (x.v6Blackhole) warns.push(zh ? "🚨 IPv6 黑洞：外网无全局 IPv6，打开网页会卡顿 1–4 秒（总分≤54）" : "🚨 IPv6 Blackhole: causes 1–4s page stalls (capped ≤54) — reconnect mobile data");
    if (x.bler !== null && x.bler >= 10) warns.push(zh ? `🚨 误块率过高 (${x.bler}%)：频繁丢包重传（总分≤48）` : `🚨 Severe BLER (${x.bler}%): heavy retransmissions (capped ≤48)`);
    if (x.sinr !== null && x.sinr <= 0) warns.push(zh ? `🚨 噪声压过信号 (SINR ${x.sinr} dB)：总分≤42` : `🚨 Noise exceeds signal (SINR ${x.sinr} dB): capped ≤42`);
    if (x.rsrp !== null && x.rsrp <= -108) warns.push(zh ? `🚨 信号濒临断线 (${x.rsrp} dBm)：总分≤40` : `🚨 Near-disconnect signal (${x.rsrp} dBm): capped ≤40`);
    if (x.isNsa && ((x.ancRsrp !== null && x.ancRsrp <= -105) || (x.ancSinr !== null && x.ancSinr <= 0))) warns.push(zh ? `🚨 5G NSA 4G 锚点过弱 (${x.ancRsrp} dBm / SINR ${x.ancSinr} dB)：总分≤58` : `🚨 Weak 5G NSA 4G Anchor (${x.ancRsrp} dBm): capped ≤58`);
    if (x.stopLoss) warns.push(zh ? "🛑 室内物理极限：若全屋开窗均如此弱，建议上外置 4×4 天线/室外 CPE 或换运营商卡" : "🛑 Indoor physical limit: if all open windows stay this weak, use external 4×4 antenna/outdoor CPE or another carrier");
    if (x.temp !== null && x.temp >= 75) warns.push(zh ? `🔥 机身偏热 ${x.temp}°C，避开阳光直晒防止降速` : `🔥 Warm (${x.temp}°C) — keep shaded & ventilated to prevent throttling`);
    if (x.flips >= 2) warns.push(zh ? `⚠️ 30s 内基站跳变 ${x.flips} 次（乒乓切换）` : `⚠️ Ping-pong handover (${x.flips} flips in 30s)`);
    document.getElementById("wb-warn").innerHTML = warns.map((w) => `<div style="background:rgba(239,68,68,.18);border:1px solid #ef4444;color:#fecaca;padding:8px 10px;border-radius:10px;margin-bottom:8px;font-size:12px;">${w}</div>`).join("");

    const se = document.getElementById("wb-score"); se.textContent = x.sc; se.style.color = col(x.sc);
    document.getElementById("wb-grade").textContent = x.sc >= 80 ? (zh ? "极佳" : "Excellent") : x.sc >= 68 ? (zh ? "良好" : "Good") : x.sc >= 52 ? (zh ? "一般" : "Fair") : (zh ? "较差" : "Weak");
    document.getElementById("wb-qoe").textContent = x.sc >= 80
      ? (zh ? "✨ 体感：4K、视频会议、低延迟游戏与大文件上传都很稳" : "✨ Feel: Silky smooth for 4K, video calls, gaming & uploads")
      : x.sc >= 68 ? (zh ? "✨ 体感：日常刷视频开会顺畅，微调角度还能更快" : "✨ Feel: Smooth daily use; fine-tune angle for extra headroom")
      : x.sc >= 52 ? (zh ? "✨ 体感：浏览够用，但上传或视频容易抖动，建议继续找窗位" : "✨ Feel: Browsing OK, calls/uploads may stutter — try closer to a window")
      : (zh ? "✨ 体感：偏慢或不稳定，请挪到窗边高处或先解决红色告警" : "✨ Feel: Slow/unstable — move near a window or fix red alerts");
    document.getElementById("wb-smooth").textContent = zh ? `5次稳定均分: ${x.sm} | 最高: ${topBest}` : `5-sample avg: ${x.sm} | Best: ${topBest}`;
    document.getElementById("wb-tech").innerHTML = zh
      ? `<b>制式基站：</b>${x.mode} ${x.band} (${x.bw}MHz${x.caBw ? '+CA ' + x.caBw + 'M' : ''}) · gNB ${x.enb || '-'} / PCI ${x.pci || '-'}${x.isNsa ? ' · 4G锚点 ' + x.ancRsrp + 'dBm' : ''}<br/><b>RSRP (强度)：</b>${x.rsrp ?? "-"} dBm（目标>-80，雨衰余量 ${x.rsrp != null ? (x.rsrp + 95) + 'dB' : '-'}）<br/><b>SINR (纯净度)：</b>${x.sinr ?? "-"} dB（目标≥15，最核心速度指标）<br/><b>MIMO / 上行：</b>Rank ${x.rank ?? "-"} · 误块 ${x.bler ?? "-"}% · UL_MCS ${x.ulMcs ?? "-"}<br/><b>同频隔离 / 散热：</b>邻区差 ${x.gap ?? "-"} dB（≥10佳）· 温度 ${x.temp ?? "-"}°C · CPU ${x.cpu ?? "-"}%`
      : `<b>Tower &amp; Band:</b> ${x.mode} ${x.band} (${x.bw}MHz${x.caBw ? '+CA ' + x.caBw + 'M' : ''}) · gNB ${x.enb || '-'} / PCI ${x.pci || '-'}${x.isNsa ? ' · 4G Anchor ' + x.ancRsrp + 'dBm' : ''}<br/><b>RSRP (Power):</b> ${x.rsrp ?? "-"} dBm (aim >-80; fade margin ${x.rsrp != null ? (x.rsrp + 95) + 'dB' : '-'})<br/><b>SINR (Clarity):</b> ${x.sinr ?? "-"} dB (aim ≥15; #1 speed &amp; low-lag driver)<br/><b>MIMO / Uplink:</b> Rank ${x.rank ?? "-"} · BLER ${x.bler ?? "-"}% · UL_MCS ${x.ulMcs ?? "-"}<br/><b>Isolation / Heat:</b> Co-Ch Gap ${x.gap ?? "-"} dB (≥10 clean) · Temp ${x.temp ?? "-"}°C · CPU ${x.cpu ?? "-"}%`;
  };

  let pciWin = [], sinrWin = [];
  const poll = async () => {
    try {
      const [net, nb, r133, cpuR, tmpR] = await Promise.all([cgi(205), cgi(282), cgi(133), cgi(1015), cgi(1016)]);
      if (!net.success) throw new Error("Session expired");
      const mode = String(net.network_type_str || ""), is5g = mode.toUpperCase().includes("5G") || !!net.RSRP_5G;
      const bw = num(is5g ? net.bandwidth_5g : net.bandwidth) || (is5g ? 40 : 15);
      const caBw = num(net.ca_bandwidth) || 0;
      const caActive = caBw > 0 || (String(net.ca_state || "").trim() !== "" && String(net.ca_state || "").trim() !== "0" && String(net.ca_state || "").trim() !== "-") || !!String(net.CA_COMBINATION || "").trim();
      const rsrp = num(is5g ? net.RSRP_5G : net.RSRP), sinr = num(is5g ? net.SINR_5G : net.SINR);
      const ancRsrp = is5g ? num(net.RSRP) : null, ancSinr = is5g ? num(net.SINR) : null;
      const isNsa = mode.toUpperCase().includes("NSA") || (is5g && ancRsrp !== null);
      const rsrqRaw = num(is5g ? net.RSRQ_5G : net.RSRQ), rsrq = (rsrqRaw !== null && rsrqRaw >= -43 && rsrqRaw <= 0) ? rsrqRaw : null, rank = num(is5g ? net.rank_5g : net.rank_4g);
      const bler = num(is5g ? net.bler_5g : net.bler_4g), ulMcs = num(is5g ? net.ul_mcs_5g : net.ul_mcs);
      const pci = String((is5g ? net.PCI_5G : net.PCI) || ""), enb = String((is5g ? net.ENODEBID_5G : net.ENODEBID) || "");
      const freq = String((is5g ? net.FREQ_5G : net.FREQ) || ""), band = (is5g ? "n" + (net.currentband_5g || "") : "B" + (net.currentband || ""));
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
      if (sinr !== null) { sinrWin.push(sinr); if (sinrWin.length > 15) sinrWin.shift(); }
      let sinrStd = 0;
      if (sinrWin.length >= 3) {
        const avg = sinrWin.reduce((a, b) => a + b, 0) / sinrWin.length;
        sinrStd = Math.sqrt(sinrWin.reduce((a, b) => a + (b - avg) * (b - avg), 0) / sinrWin.length);
      }

      const effBw = bw + (caBw > 0 ? caBw : (caActive ? 20 : 0));
      let bwF = is5g ? Math.min(1, 0.48 + 0.52 * Math.sqrt(Math.max(5, Math.min(100, effBw)) / 100) + ((mode.toUpperCase().includes("SA") && !isNsa) ? 0.03 : 0))
                     : Math.min(0.66, 0.28 + 0.30 * Math.sqrt(Math.max(5, Math.min(60, effBw)) / 20));
      if (caActive || caBw > 0) bwF = Math.min(1, bwF + (is5g ? 0.08 : 0.06));
      const rkF = rank === null ? 0.85 : rank >= 4 ? 1.0 : rank === 2 ? 0.93 : rank === 1 ? 0.66 : 0.35;
      const blF = bler === null ? 0.96 : Math.max(0.30, 1 - (Math.max(0, bler) / 100) * 2.2);
      const capPts = 54 * bwF * (0.18 + 0.82 * shannonSinr(sinr)) * rkF * blF;
      const rsrpPts = 22 * rsrpNorm(rsrp);
      const rsrqPts = rsrq === null ? 3.8 : Math.max(0, Math.min(6, ((rsrq + 18) / 11) * 6));
      const domPts = gap === null ? 6.5 : Math.max(0, Math.min(8, ((gap + 2) / 14) * 8));
      const stabPts = Math.max(0, 10 - Math.min(6, flips * 2.5) - Math.min(4, Math.max(0, sinrStd - 1.2) * 0.9));
      let sc = capPts + rsrpPts + rsrqPts + domPts + stabPts - (temp !== null ? (temp >= 85 ? 10 : temp >= 82 ? 6 : temp >= 78 ? 2 : 0) : 0);
      if (v6Blackhole) sc = Math.min(sc, 54);
      if (bler !== null && bler >= 10) sc = Math.min(sc, 48);
      if (sinr !== null && sinr <= 0) sc = Math.min(sc, 42);
      if (rsrp !== null && rsrp <= -108) sc = Math.min(sc, 40);
      if (temp !== null && temp >= 85) sc = Math.min(sc, 65);
      if (isNsa && ((ancRsrp !== null && ancRsrp <= -105) || (ancSinr !== null && ancSinr <= 0))) sc = Math.min(sc, 58);
      sc = Math.max(0, Math.min(100, Math.round(sc)));
      const stopLoss = (rsrp !== null && rsrp <= -100) || (sinr !== null && sinr <= 3 && rsrp !== null && rsrp <= -95);

      hist.push({ score: sc });
      if (hist.length > 20) hist.shift();
      const r5 = hist.slice(-5);
      const sm = Math.round(r5.reduce((a, x) => a + x.score, 0) / r5.length);
      if (hist.length >= 3 && sm > best) { best = sm; bestName = `Prev (${curDeg}°)`; }
      beep(sc);

      lastSnap = { sc, sm, mode, isNsa, band, bw, caBw, pci, enb, rsrp, sinr, ancRsrp, ancSinr, rank, bler, ulMcs, gap, temp, cpu, v6Blackhole, flips, stopLoss };
      drawSnap(lastSnap);
    } catch (e) {
      document.getElementById("wb-verdict").textContent = "Error: " + e.message;
    }
  };
  renderUiText();
  poll();
  timer = setInterval(poll, 2000);
})();

  }

  function ensureFloatingBtn() {
    if (document.getElementById("wb-float-launch")) return;
    const btn = document.createElement("button");
    btn.id = "wb-float-launch";
    btn.textContent = "📶 FWA Score";
    btn.style.cssText =
      "position:fixed;right:14px;bottom:18px;z-index:999998;background:#2563eb;color:#fff;border:2px solid #38bdf8;" +
      "border-radius:999px;padding:10px 16px;font-size:14px;font-weight:800;box-shadow:0 6px 20px rgba(0,0,0,.45);" +
      "cursor:pointer;font-family:-apple-system,BlinkMacSystemFont,sans-serif;";
    btn.onclick = launchHud;
    document.body.appendChild(btn);
  }

  ensureFloatingBtn();
  setInterval(ensureFloatingBtn, 3000);
})();
