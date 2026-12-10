#!/usr/bin/env node
// Draws the extra app icons (cutesy and incognito) that come with Fanficly
// Cloud+, next to the color themes' icons (#271).
//
// Every icon is an SVG drawn here, rendered by Chromium through Playwright:
//   light   the icon as the home screen shows it
//   dark    a darker background for iOS's dark icons; the artwork stays
//   tinted  the artwork alone in grays on a clear background (iOS tints it)
//
// Writes, for each icon in ICONS:
//   apple/Fanficly/Assets.xcassets/AppIcon-<Name>.appiconset/      (light, dark, tinted)
//   apple/Fanficly/Assets.xcassets/AppIconPreview-<Name>.imageset/ (256 px light and dark,
//     for Settings and the Mac's Dock)
//   windows/src/Fanficly.App/Assets/Themes/AppIcon-<Name>.ico and .png (128 px), in the
//     Windows icon's rounded square
// and, with --sheet <out.png>, a contact sheet of them all.
//
// Run from apple/:  node bin/make-extra-icons.mjs   (needs Playwright's Chromium)
// Keep ICONS in step with AppIcon (Fanficly/DesignSystem/AppIcon.swift) and the
// Windows app's AppIcons (Fanficly.Core/Settings/AppIcon.cs).
import { createRequire } from "node:module";
import fs from "node:fs";

// require() so a global Playwright (NODE_PATH) is found too.
const { chromium } = createRequire(import.meta.url)("playwright");

const CATALOG = "Fanficly/Assets.xcassets";
const WINDOWS = "../windows/src/Fanficly.App/Assets/Themes";
const S = 1024;

// ---------------------------------------------------------------- helpers

/// The variant being drawn ("light", "dark" or "tinted"), for the few
/// shapes that change in the tinted icon.
let variant = "light";

const f = (n) => Number(n.toFixed(2));

function gradient(id, stops, { x1 = 0, y1 = 0, x2 = 0, y2 = 1 } = {}) {
  const s = stops.map((c, i) => `<stop offset="${f(i / (stops.length - 1))}" stop-color="${c}"/>`).join("");
  return `<linearGradient id="${id}" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}">${s}</linearGradient>`;
}

function shadowFilter(id, { dy = 18, blur = 12, opacity = 0.3 } = {}) {
  return `<filter id="${id}" x="-30%" y="-30%" width="160%" height="160%">
    <feDropShadow dx="0" dy="${dy}" stdDeviation="${blur}" flood-color="#000" flood-opacity="${opacity}"/></filter>`;
}

/// The Fanficly open book (bin/make-icon.swift's shape) centred on cx, cy,
/// `scale` of the original 60 % x 46 % of the icon.
function book({ cx = 512, cy = 512, scale = 1, ink = "#FAFAFA", line = "#3B2E8C", shadow = "url(#shadow)" }) {
  // Tinted: the text lines are dark, as the purple tinted icon's are cut out.
  if (variant === "tinted") line = "#2A2A2A";
  const W = S * 0.6 * scale;
  const H = S * 0.46 * scale;
  const hw = W / 2, hh = H / 2;
  const fan = H * 0.06, drop = H * 0.05, gap = S * 0.018 * scale;
  const quad = (pts) => {
    const r = S * 0.015 * scale;
    let d = "";
    for (let i = 0; i < 4; i++) {
      const c = pts[i], p = pts[(i + 3) % 4], n = pts[(i + 1) % 4];
      const unit = (a) => { const l = Math.hypot(a[0], a[1]); return [a[0] / l, a[1] / l]; };
      const tp = unit([p[0] - c[0], p[1] - c[1]]), tn = unit([n[0] - c[0], n[1] - c[1]]);
      const s0 = [c[0] + tp[0] * r, c[1] + tp[1] * r], e0 = [c[0] + tn[0] * r, c[1] + tn[1] * r];
      d += `${i ? "L" : "M"}${f(s0[0])},${f(s0[1])} Q${f(c[0])},${f(c[1])} ${f(e0[0])},${f(e0[1])} `;
    }
    return d + "Z";
  };
  const left = quad([[cx - hw, cy - hh + fan], [cx - gap, cy - hh + drop], [cx - gap, cy + hh - drop], [cx - hw, cy + hh - fan]]);
  const right = quad([[cx + gap, cy - hh + drop], [cx + hw, cy - hh + fan], [cx + hw, cy + hh - fan], [cx + gap, cy + hh - drop]]);
  const pageW = hw - gap, pad = pageW * 0.16, full = pageW - pad * 2, lh = H * 0.045, step = (H * 0.62) / 5;
  let lines = "";
  for (let k = 0; k < 5; k++) {
    const y = cy - H * 0.271 + k * step;
    lines += `<rect x="${f(cx - hw + pad)}" y="${f(y)}" width="${f(full * (k ? 1 : 0.6))}" height="${f(lh)}"/>`;
    lines += `<rect x="${f(cx + gap + pad)}" y="${f(y)}" width="${f(full * (k ? 1 : 0.55))}" height="${f(lh)}"/>`;
  }
  return `<g filter="${shadow}" fill="${ink}"><path d="${left}"/><path d="${right}"/></g><g fill="${line}">${lines}</g>`;
}

/// A five-petal cherry blossom: notched petals, a darker heart and stamens.
function sakura(cx, cy, r, { rot = 0, petal = "#FFA8C5", edge = "#FFE6EF", heart = "#EC5A8C", stamen = "#B8264F", outline = "#F07FA6" } = {}) {
  // One petal pointing up from the centre, with the notch at its tip.
  const w = r * 0.62;
  const p = `M0,0 C${f(-w)},${f(-r * 0.25)} ${f(-w * 0.95)},${f(-r * 0.9)} ${f(-r * 0.2)},${f(-r)} L0,${f(-r * 0.86)} L${f(r * 0.2)},${f(-r)} C${f(w * 0.95)},${f(-r * 0.9)} ${f(w)},${f(-r * 0.25)} 0,0 Z`;
  const id = `sk${Math.round(cx)}x${Math.round(cy)}`;
  let petals = "";
  for (let i = 0; i < 5; i++) petals += `<path d="${p}" transform="rotate(${i * 72})"/>`;
  let stamens = "";
  for (let i = 0; i < 5; i++) {
    const a = ((i * 72 + 36) * Math.PI) / 180;
    const x = Math.sin(a) * r * 0.3, y = -Math.cos(a) * r * 0.3;
    stamens += `<line x1="0" y1="0" x2="${f(x)}" y2="${f(y)}"/><circle cx="${f(x)}" cy="${f(y)}" r="${f(r * 0.055)}"/>`;
  }
  return `<g transform="translate(${f(cx)},${f(cy)}) rotate(${rot})">
    <radialGradient id="${id}" cx="0" cy="0" r="${f(r)}" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="${heart}"/><stop offset="0.45" stop-color="${petal}"/><stop offset="1" stop-color="${edge}"/></radialGradient>
    <g fill="url(#${id})" stroke="${outline}" stroke-width="${f(r * 0.025)}" stroke-linejoin="round">${petals}</g>
    <g stroke="${stamen}" stroke-width="${f(r * 0.04)}" fill="${stamen}" stroke-linecap="round">${stamens}</g>
    <circle r="${f(r * 0.1)}" fill="${stamen}"/></g>`;
}

/// A single loose petal, for the ones drifting down.
function petal(cx, cy, r, rot, fill = "#FFB0C8") {
  const w = r * 0.62;
  const p = `M0,${f(r / 2)} C${f(-w)},${f(r * 0.25)} ${f(-w * 0.95)},${f(-r * 0.4)} ${f(-r * 0.2)},${f(-r / 2)} L0,${f(-r * 0.36)} L${f(r * 0.2)},${f(-r / 2)} C${f(w * 0.95)},${f(-r * 0.4)} ${f(w)},${f(r * 0.25)} 0,${f(r / 2)} Z`;
  return `<path d="${p}" fill="${fill}" transform="translate(${f(cx)},${f(cy)}) rotate(${rot})"/>`;
}

/// A daisy-like flower: round petals around a centre.
function flower(cx, cy, r, { petals = 8, fill = "#FFFFFF", centre = "#FFC83D", rot = 0 } = {}) {
  let out = "";
  for (let i = 0; i < petals; i++) {
    out += `<ellipse cx="0" cy="${f(-r * 0.58)}" rx="${f(r * 0.3)}" ry="${f(r * 0.45)}" transform="rotate(${f((i * 360) / petals)})"/>`;
  }
  return `<g transform="translate(${f(cx)},${f(cy)}) rotate(${rot})"><g fill="${fill}">${out}</g><circle r="${f(r * 0.34)}" fill="${centre}"/></g>`;
}

function tulip(cx, cy, r, fill, { rot = 0 } = {}) {
  const d = `M${f(-r)},${f(-r * 0.2)} C${f(-r)},${f(r * 0.8)} ${f(r)},${f(r * 0.8)} ${f(r)},${f(-r * 0.2)} L${f(r * 0.55)},${f(-r)} L${f(r * 0.25)},${f(-r * 0.45)} L0,${f(-r * 1.05)} L${f(-r * 0.25)},${f(-r * 0.45)} L${f(-r * 0.55)},${f(-r)} Z`;
  return `<path d="${d}" fill="${fill}" transform="translate(${f(cx)},${f(cy)}) rotate(${rot})"/>`;
}

function leaf(cx, cy, len, rot, fill) {
  const w = len * 0.42;
  return `<path d="M0,0 C${f(w)},${f(-len * 0.3)} ${f(w * 0.6)},${f(-len * 0.85)} 0,${f(-len)} C${f(-w * 0.6)},${f(-len * 0.85)} ${f(-w)},${f(-len * 0.3)} 0,0 Z" fill="${fill}" transform="translate(${f(cx)},${f(cy)}) rotate(${rot})"/>`;
}

function heart(cx, cy, r, fill, rot = 0) {
  const d = `M0,${f(r * 0.9)} C${f(-r * 1.25)},${f(r * 0.05)} ${f(-r * 1.05)},${f(-r * 1.0)} ${f(-r * 0.5)},${f(-r * 0.95)} C${f(-r * 0.2)},${f(-r * 0.93)} ${f(-r * 0.03)},${f(-r * 0.7)} 0,${f(-r * 0.5)} C${f(r * 0.03)},${f(-r * 0.7)} ${f(r * 0.2)},${f(-r * 0.93)} ${f(r * 0.5)},${f(-r * 0.95)} C${f(r * 1.05)},${f(-r * 1.0)} ${f(r * 1.25)},${f(r * 0.05)} 0,${f(r * 0.9)} Z`;
  return `<path d="${d}" fill="${fill}" transform="translate(${f(cx)},${f(cy)}) rotate(${rot})"/>`;
}

/// A heart with a light-to-deep gradient and a white shine, for the hero hearts.
function glossyHeart(id, cx, cy, r, light, deep, rot = 0) {
  return `<defs><radialGradient id="${id}" cx="0.35" cy="0.3" r="0.85">
      <stop offset="0" stop-color="${light}"/><stop offset="1" stop-color="${deep}"/></radialGradient></defs>
    ${heart(cx, cy, r, `url(#${id})`, rot)}
    <ellipse cx="${f(cx - r * 0.45)}" cy="${f(cy - r * 0.45)}" rx="${f(r * 0.24)}" ry="${f(r * 0.14)}" fill="#FFFFFF" opacity="0.75" transform="rotate(${-35 + rot} ${f(cx - r * 0.45)} ${f(cy - r * 0.45)})"/>
    <circle cx="${f(cx - r * 0.12)}" cy="${f(cy - r * 0.62)}" r="${f(r * 0.06)}" fill="#FFFFFF" opacity="0.8"/>`;
}

/// A cut gem: a hexagon with a lighter top facet.
function gem(cx, cy, r, base, light) {
  const pts = (k) => [0, 1, 2, 3, 4, 5].map((i) => {
    const a = ((i * 60 - 90) * Math.PI) / 180;
    return `${f(cx + Math.cos(a) * r * k)},${f(cy + Math.sin(a) * r * k)}`;
  }).join(" ");
  return `<polygon points="${pts(1)}" fill="${base}" stroke="#B97810" stroke-width="${f(r * 0.18)}" stroke-linejoin="round"/>
    <polygon points="${pts(0.55)}" fill="${light}"/>
    <circle cx="${f(cx - r * 0.25)}" cy="${f(cy - r * 0.3)}" r="${f(r * 0.16)}" fill="#FFFFFF" opacity="0.85"/>`;
}

/// A four-pointed sparkle.
function sparkle(cx, cy, r, fill, rot = 0) {
  const k = r * 0.18;
  const d = `M0,${f(-r)} C${f(k)},${f(-k)} ${f(k)},${f(-k)} ${f(r)},0 C${f(k)},${f(k)} ${f(k)},${f(k)} 0,${f(r)} C${f(-k)},${f(k)} ${f(-k)},${f(k)} ${f(-r)},0 C${f(-k)},${f(-k)} ${f(-k)},${f(-k)} 0,${f(-r)} Z`;
  return `<path d="${d}" fill="${fill}" transform="translate(${f(cx)},${f(cy)}) rotate(${rot})"/>`;
}

function star(cx, cy, r, fill, rot = 0) {
  let d = "";
  for (let i = 0; i < 10; i++) {
    const a = ((i * 36 - 90 + rot) * Math.PI) / 180;
    const rr = i % 2 ? r * 0.45 : r;
    d += `${i ? "L" : "M"}${f(cx + Math.cos(a) * rr)},${f(cy + Math.sin(a) * rr)} `;
  }
  return `<path d="${d}Z" fill="${fill}" stroke="${fill}" stroke-width="${f(r * 0.18)}" stroke-linejoin="round"/>`;
}

// ---------------------------------------------------------------- the icons
//
// Each icon: name (the asset name), group, background stops for light and dark,
// and art(): the foreground, the same in every variant.

const ICONS = [
  // Cutesy: the Fanficly book, dressed up.
  {
    name: "CherryBlossom",
    bg: ["#FFEAF1", "#F9C3D6"],
    darkBg: ["#3A2238", "#1F1222"],
    art: () => `
      ${book({ cy: 660, scale: 0.74, line: "#E5799F" })}
      <g fill="none" stroke="#8B5A4A" stroke-linecap="round">
        <path d="M-10,360 C150,330 260,250 400,225 C540,200 660,150 840,60" stroke-width="34"/>
        <path d="M400,225 C440,170 450,110 500,60" stroke-width="18"/>
        <path d="M250,300 C260,360 240,400 270,450" stroke-width="16"/>
        <path d="M640,160 C690,190 720,250 760,290" stroke-width="15"/>
      </g>
      ${sakura(170, 330, 150, { rot: 10 })}
      ${sakura(420, 220, 170, { rot: -8 })}
      ${sakura(680, 160, 130, { rot: 20 })}
      ${sakura(285, 470, 92, { rot: 30 })}
      ${sakura(790, 320, 96, { rot: -20 })}
      ${sakura(545, 105, 80, { rot: 5 })}
      ${petal(880, 500, 56, 35)}
      ${petal(140, 600, 46, -40, "#FFD6E3")}
      ${petal(890, 830, 50, 15)}
      ${petal(130, 860, 44, 60)}
      ${petal(800, 620, 38, -25, "#FFD6E3")}`,
  },
  {
    name: "Flowers",
    bg: ["#E3F6EA", "#ADDCC2"],
    darkBg: ["#183329", "#0C1D17"],
    art: () => `
      ${book({ cy: 470, scale: 0.84, line: "#4E9C78" })}
      ${leaf(170, 930, 230, -30, "#4FA36F")}
      ${leaf(250, 950, 200, 18, "#3E8E5D")}
      ${leaf(780, 950, 220, -22, "#4FA36F")}
      ${leaf(860, 930, 240, 30, "#3E8E5D")}
      ${leaf(520, 990, 180, -8, "#4FA36F")}
      ${tulip(420, 770, 62, "#FF8FAE", { rot: -12 })}
      ${tulip(640, 790, 58, "#FFB35C", { rot: 10 })}
      ${flower(170, 760, 110, { fill: "#FFFFFF", centre: "#FFC83D", petals: 9, rot: 8 })}
      ${flower(860, 740, 100, { fill: "#FFFFFF", centre: "#FFC83D", petals: 9, rot: -6 })}
      ${flower(530, 860, 80, { fill: "#FFD1E0", centre: "#F2789E", petals: 6, rot: 20 })}
      ${flower(310, 890, 62, { fill: "#C9B8FF", centre: "#FFF0A6", petals: 6 })}
      ${flower(720, 895, 66, { fill: "#FFE27A", centre: "#F59E2E", petals: 7 })}`,
  },
  {
    name: "Crown",
    bg: ["#A98BFF", "#5B3FC4"],
    darkBg: ["#2B2160", "#120C2E"],
    art: () => `
      <defs>
        ${gradient("gold", ["#FFF3B0", "#FFD45C", "#F2A922", "#E08C12"])}
        <radialGradient id="glow" cx="0.5" cy="0.42" r="0.5">
          <stop offset="0" stop-color="#FFF6D8" stop-opacity="${variant === "dark" ? 0.3 : 0.55}"/><stop offset="0.6" stop-color="#FFE3F2" stop-opacity="0.15"/><stop offset="1" stop-color="#FFE3F2" stop-opacity="0"/></radialGradient>
      </defs>
      ${variant === "tinted" ? "" : `<circle cx="512" cy="400" r="420" fill="url(#glow)"/>`}
      ${book({ cy: 668, scale: 0.78, line: "#6C50D0" })}
      <g filter="url(#shadow)">
        <path d="M232,500 L196,200 L360,330 L512,130 L664,330 L828,200 L792,500 Z" fill="url(#gold)" stroke="#C17A0E" stroke-width="12" stroke-linejoin="round"/>
        <rect x="222" y="460" width="580" height="96" rx="28" fill="url(#gold)" stroke="#C17A0E" stroke-width="12"/>
      </g>
      <path d="M262,470 L240,270 L360,370" fill="none" stroke="#FFF8D6" stroke-width="12" stroke-linecap="round" stroke-linejoin="round" opacity="0.8"/>
      ${[[196, 190, 34], [360, 322, 24], [512, 118, 40], [664, 322, 24], [828, 190, 34]].map(([x, y, r]) =>
        `<circle cx="${x}" cy="${y}" r="${r}" fill="#FFFDF5" stroke="#C17A0E" stroke-width="8"/><circle cx="${x - r * 0.3}" cy="${y - r * 0.3}" r="${r * 0.28}" fill="#FFFFFF"/>`).join("")}
      ${gem(512, 340, 62, "#FF4F8B", "#FF9CC0")}
      ${gem(330, 420, 36, "#33C6E0", "#9BEAF5")}
      ${gem(694, 420, 36, "#33C6E0", "#9BEAF5")}
      ${gem(512, 508, 30, "#8E5CF0", "#C7AEFF")}
      ${gem(360, 508, 22, "#FF4F8B", "#FF9CC0")}
      ${gem(664, 508, 22, "#FF4F8B", "#FF9CC0")}
      ${[262, 300, 420, 450, 574, 604, 724, 762].map((x) => `<circle cx="${x}" cy="508" r="10" fill="#FFFDF5"/>`).join("")}
      ${sparkle(120, 150, 64, "#FFFFFF")}
      ${sparkle(900, 110, 50, "#FFF3B8")}
      ${sparkle(910, 420, 36, "#FFFFFF")}
      ${sparkle(110, 470, 32, "#FFF3B8")}
      ${star(160, 880, 26, "#FFE27A")}
      ${star(880, 890, 30, "#FFFFFF", 14)}`,
  },
  {
    name: "Hearts",
    bg: ["#FFD9E4", "#FF8FAB"],
    darkBg: ["#40142A", "#1F0A15"],
    art: () => `
      <g opacity="${variant === "light" ? 0.35 : 0}">
        <circle cx="150" cy="200" r="90" fill="#FFFFFF"/>
        <circle cx="880" cy="640" r="120" fill="#FFFFFF"/>
        <circle cx="820" cy="140" r="60" fill="#FFFFFF"/>
        <circle cx="120" cy="720" r="70" fill="#FFFFFF"/>
      </g>
      <g filter="url(#shadow)">${glossyHeart("big", 512, 340, 300, "#FF8FB0", "#E8174F")}</g>
      ${book({ cy: 690, scale: 0.74, line: "#F0567A" })}
      <path d="M618,760 L618,930 L648,900 L678,930 L678,760 Z" fill="#E8174F"/>
      <g filter="url(#shadow)">
        ${glossyHeart("h1", 180, 330, 86, "#FFC2D3", "#FF5C86", -18)}
        ${glossyHeart("h2", 860, 300, 98, "#FFFFFF", "#FFC7D6", 16)}
        ${glossyHeart("h3", 150, 600, 56, "#E7D6FF", "#A983F5", -8)}
        ${glossyHeart("h4", 880, 560, 60, "#FFC2D3", "#FF5C86", 10)}
      </g>
      ${heart(300, 110, 34, "#FFFFFF", -20)}
      ${heart(720, 100, 40, "#FF5C86", 18)}
      ${heart(130, 880, 34, "#FFFFFF", 12)}
      ${heart(900, 880, 40, "#E8174F", -10)}
      ${sparkle(370, 150, 30, "#FFFFFF")}
      ${sparkle(940, 440, 26, "#FFFFFF")}
      ${sparkle(90, 450, 24, "#FFFFFF")}`,
  },
  {
    name: "Sparkle",
    bg: ["#C5B8FF", "#FFC9E4"],
    bgDir: { x1: 0, y1: 0, x2: 1, y2: 1 },
    darkBg: ["#231E4D", "#3A1A35"],
    art: () => `
      ${book({ cy: 560, scale: 0.84, line: "#9A7FE8" })}
      ${sparkle(250, 200, 96, "#FFFFFF")}
      ${sparkle(790, 230, 70, "#FFF3A8")}
      ${sparkle(880, 610, 50, "#FFFFFF")}
      ${sparkle(130, 640, 44, "#FFF3A8")}
      ${star(520, 160, 40, "#FFE27A")}
      ${star(160, 860, 30, "#FFFFFF", 12)}
      ${star(860, 860, 36, "#FFE27A", -10)}
      <circle cx="660" cy="120" r="10" fill="#FFFFFF"/>
      <circle cx="380" cy="110" r="8" fill="#FFFFFF"/>
      <circle cx="930" cy="430" r="9" fill="#FFFFFF"/>
      <circle cx="90" cy="460" r="8" fill="#FFFFFF"/>`,
  },

  // Incognito: nothing about books or reading, and nothing that copies
  // another app's icon (App Review 4.1).
  {
    name: "Notepad",
    incognito: true,
    bg: ["#F4EFE4", "#E3D9C6"],
    darkBg: ["#2C2924", "#1B1915"],
    art: () => `
      <g filter="url(#shadow)">
        <rect x="262" y="196" width="460" height="620" rx="36" fill="#FFFFFF"/>
      </g>
      <rect x="262" y="196" width="460" height="120" rx="36" fill="#5B8DEF"/>
      <rect x="262" y="270" width="460" height="46" fill="#5B8DEF"/>
      ${[0, 1, 2, 3, 4, 5].map((i) => `<rect x="312" y="${380 + i * 66}" width="${i === 5 ? 200 : 360}" height="14" rx="7" fill="${variant === "tinted" ? "#8A8A8A" : "#C9D6EE"}"/>`).join("")}
      <g transform="rotate(38 700 600)" filter="url(#shadow)">
        <rect x="660" y="330" width="80" height="420" rx="12" fill="#FFC94A"/>
        <rect x="660" y="330" width="80" height="60" rx="12" fill="#F28CA0"/>
        <rect x="660" y="372" width="80" height="22" fill="#B8BCC6"/>
        <path d="M660,750 L740,750 L700,840 Z" fill="#F3D9B1"/>
        <path d="M686,810 L714,810 L700,840 Z" fill="#3A3A3A"/>
      </g>`,
  },
  {
    name: "Sunny",
    incognito: true,
    bg: ["#FFF3D1", "#FFCF8A"],
    darkBg: ["#3A2A14", "#21170A"],
    art: () => {
      let rays = "";
      for (let i = 0; i < 12; i++) rays += `<rect x="494" y="150" width="36" height="110" rx="18" fill="#FFB020" transform="rotate(${i * 30} 512 512)"/>`;
      return `${rays}<g filter="url(#shadow)"><circle cx="512" cy="512" r="190" fill="#FF9F1C"/></g>
        <circle cx="512" cy="512" r="190" fill="url(#sunGlow)"/>
        <defs><radialGradient id="sunGlow" cx="0.4" cy="0.35" r="0.7"><stop offset="0" stop-color="#FFD36B"/><stop offset="1" stop-color="#FF9F1C"/></radialGradient></defs>`;
    },
  },
  {
    name: "Shapes",
    incognito: true,
    bg: ["#F7F2EA", "#EAE1D3"],
    darkBg: ["#25221E", "#171512"],
    art: () => `
      <g filter="url(#shadow)">
        <circle cx="400" cy="420" r="170" fill="#4A7BD8"/>
        <rect x="500" y="470" width="270" height="270" rx="34" fill="#F2B33D"/>
        <path d="M300,780 L430,560 L560,780 Z" fill="#E8665A" stroke="#E8665A" stroke-width="30" stroke-linejoin="round"/>
      </g>`,
  },
  {
    name: "Moon",
    incognito: true,
    bg: ["#33467A", "#1C2647"],
    darkBg: ["#141B33", "#0A0E1C"],
    art: () => `
      <defs><mask id="crescent"><rect width="1024" height="1024" fill="#fff"/><circle cx="600" cy="420" r="210" fill="#000"/></mask></defs>
      <g filter="url(#shadow)"><circle cx="480" cy="520" r="250" fill="#FFE7A3" mask="url(#crescent)"/></g>
      ${sparkle(760, 640, 46, "#FFFFFF")}
      ${sparkle(800, 250, 30, "#FFE7A3")}
      <circle cx="250" cy="210" r="10" fill="#FFFFFF"/>
      <circle cx="680" cy="830" r="8" fill="#FFFFFF"/>
      <circle cx="880" cy="460" r="7" fill="#FFFFFF"/>
      <circle cx="170" cy="760" r="9" fill="#FFFFFF"/>`,
  },
  {
    name: "Plant",
    incognito: true,
    bg: ["#E6F4E2", "#BFE0B8"],
    darkBg: ["#18301A", "#0D1C0F"],
    art: () => `
      <path d="M512,640 C512,520 505,430 512,330" fill="none" stroke="#3E8E4F" stroke-width="22" stroke-linecap="round"/>
      ${leaf(512, 450, 250, -55, "#5DB56E")}
      ${leaf(512, 380, 230, 52, "#4CA45F")}
      ${leaf(512, 340, 140, -6, "#6CC47C")}
      <g filter="url(#shadow)">
        <path d="M330,620 L694,620 L650,880 C646,902 630,914 610,914 L414,914 C394,914 378,902 374,880 Z" fill="#D9774B"/>
        <rect x="300" y="590" width="424" height="92" rx="22" fill="#E88A5C"/>
      </g>`,
  },
];

// ---------------------------------------------------------------- rendering

function svg(icon, which) {
  variant = which;
  const defs = [shadowFilter("shadow")];
  let background = "";
  if (variant !== "tinted") {
    const stops = variant === "dark" ? icon.darkBg : icon.bg;
    defs.push(gradient("bg", stops, icon.bgDir));
    background = `<rect width="${S}" height="${S}" fill="url(#bg)"/>`;
  }
  // Tinted: the artwork in grays (iOS colors it), lightened a little so the
  // shapes stay apart once tinted.
  const art = variant === "tinted"
    ? `<g style="filter: grayscale(1) brightness(1.1) contrast(1.15)">${icon.art()}</g>`
    : icon.art();
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${S}" height="${S}" viewBox="0 0 ${S} ${S}"><defs>${defs.join("")}</defs>${background}${art}</svg>`;
}

async function render(page, markup, px, { windows = false } = {}) {
  // Windows icons: the light icon in the Windows icon's rounded square
  // (Assets/Fanficly.ico: 246 of 256 px, corners of 48 px).
  const inner = windows
    ? `<div style="position:absolute;left:${(px * 5) / 256}px;top:${(px * 5) / 256}px;width:${(px * 246) / 256}px;height:${(px * 246) / 256}px;border-radius:${(px * 48) / 256}px;overflow:hidden">${markup.replace(/width="1024" height="1024"/, 'width="100%" height="100%"')}</div>`
    : markup.replace(/width="1024" height="1024"/, `width="${px}" height="${px}"`);
  await page.setViewportSize({ width: px, height: px });
  await page.setContent(`<html><body style="margin:0;background:transparent;position:relative;width:${px}px;height:${px}px">${inner}</body></html>`);
  return page.screenshot({ omitBackground: true, clip: { x: 0, y: 0, width: px, height: px } });
}

/// An .ico of PNG images, largest last as Windows expects none in particular.
function ico(pngs) {
  const header = Buffer.alloc(6);
  header.writeUInt16LE(0, 0);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(pngs.length, 4);
  const dir = Buffer.alloc(16 * pngs.length);
  let offset = 6 + dir.length;
  pngs.forEach(({ px, data }, i) => {
    const o = i * 16;
    dir.writeUInt8(px >= 256 ? 0 : px, o);
    dir.writeUInt8(px >= 256 ? 0 : px, o + 1);
    dir.writeUInt8(0, o + 2);
    dir.writeUInt8(0, o + 3);
    dir.writeUInt16LE(1, o + 4);
    dir.writeUInt16LE(32, o + 6);
    dir.writeUInt32LE(data.length, o + 8);
    dir.writeUInt32LE(offset, o + 12);
    offset += data.length;
  });
  return Buffer.concat([header, dir, ...pngs.map((p) => p.data)]);
}

function writeJSON(file, data) {
  fs.writeFileSync(file, JSON.stringify(data, null, 2) + "\n");
}

const appiconContents = {
  images: [
    { filename: "icon-1024.png", idiom: "universal", platform: "ios", size: "1024x1024" },
    { appearances: [{ appearance: "luminosity", value: "dark" }], filename: "icon-1024-dark.png", idiom: "universal", platform: "ios", size: "1024x1024" },
    { appearances: [{ appearance: "luminosity", value: "tinted" }], filename: "icon-1024-tinted.png", idiom: "universal", platform: "ios", size: "1024x1024" },
  ],
  info: { author: "xcode", version: 1 },
};

const previewContents = {
  images: [
    { filename: "preview.png", idiom: "universal" },
    { appearances: [{ appearance: "luminosity", value: "dark" }], filename: "preview-dark.png", idiom: "universal" },
  ],
  info: { author: "xcode", version: 1 },
};

async function main() {
  const args = process.argv.slice(2);
  const sheetAt = args.indexOf("--sheet");
  const sheet = sheetAt >= 0 ? args[sheetAt + 1] : null;
  const only = args.includes("--sheet-only");
  const pickAt = args.indexOf("--only");
  const picked = pickAt >= 0 ? args[pickAt + 1].split(",") : null;
  const icons = picked ? ICONS.filter((i) => picked.includes(i.name)) : ICONS;
  if (!only && !fs.existsSync(`${CATALOG}/AppIcon.appiconset`)) {
    console.error("Run from apple/ (no Fanficly/Assets.xcassets/AppIcon.appiconset here)");
    process.exit(1);
  }
  const browser = await chromium.launch();
  const page = await browser.newPage();
  try {
    if (!only) {
      for (const icon of icons) {
        const dir = `${CATALOG}/AppIcon-${icon.name}.appiconset`;
        fs.mkdirSync(dir, { recursive: true });
        fs.writeFileSync(`${dir}/icon-1024.png`, await render(page, svg(icon, "light"), S));
        fs.writeFileSync(`${dir}/icon-1024-dark.png`, await render(page, svg(icon, "dark"), S));
        fs.writeFileSync(`${dir}/icon-1024-tinted.png`, await render(page, svg(icon, "tinted"), S));
        writeJSON(`${dir}/Contents.json`, appiconContents);
        const preview = `${CATALOG}/AppIconPreview-${icon.name}.imageset`;
        fs.mkdirSync(preview, { recursive: true });
        fs.writeFileSync(`${preview}/preview.png`, await render(page, svg(icon, "light"), 256));
        fs.writeFileSync(`${preview}/preview-dark.png`, await render(page, svg(icon, "dark"), 256));
        writeJSON(`${preview}/Contents.json`, previewContents);
        if (fs.existsSync(WINDOWS)) {
          const sizes = [16, 24, 32, 48, 64, 128, 256];
          const pngs = [];
          for (const px of sizes) pngs.push({ px, data: await render(page, svg(icon, "light"), px, { windows: true }) });
          fs.writeFileSync(`${WINDOWS}/AppIcon-${icon.name}.ico`, ico(pngs));
          fs.writeFileSync(`${WINDOWS}/AppIcon-${icon.name}.png`, pngs.find((p) => p.px === 128).data);
        }
        console.log(`wrote ${icon.name}`);
      }
    }
    if (sheet) {
      const cell = picked ? 440 : 220;
      const row = (variant) => icons.map((icon) => {
        // As images, so each icon's ids (bg, shadow, …) stay its own.
        const s = `<img width="${cell - 40}" height="${cell - 40}" src="data:image/svg+xml;base64,${Buffer.from(svg(icon, variant)).toString("base64")}">`;
        const bg = variant === "tinted" ? "#000" : "transparent";
        return `<div style="width:${cell}px;text-align:center;font:14px -apple-system,Helvetica,sans-serif;color:#333">
          <div style="width:${cell - 40}px;height:${cell - 40}px;margin:0 auto;border-radius:${(cell - 40) * 0.2237}px;overflow:hidden;background:${bg}">${s}</div>
          <div style="margin-top:8px">${icon.name.replace(/([a-z])([A-Z])/g, "$1 $2")}</div></div>`;
      }).join("");
      const html = `<html><body style="margin:0;background:#F2F2F7;padding:24px;width:${icons.length * cell}px">
        ${["light", "dark", "tinted"].map((v) => `<div style="font:600 16px -apple-system,Helvetica,sans-serif;margin:8px 0 12px">${v}</div><div style="display:flex">${row(v)}</div>`).join("")}
      </body></html>`;
      await page.setViewportSize({ width: icons.length * cell + 48, height: 3 * (cell + 60) + 40 });
      await page.setContent(html);
      fs.writeFileSync(sheet, await page.screenshot({ fullPage: true }));
      console.log(`wrote ${sheet}`);
    }
  } finally {
    await browser.close();
  }
}

main();
