// Draws GUI trees serialized by the Luau mock (mock/serialize.luau) as
// absolutely positioned DOM, re-implementing Roblox's 2D layout rules:
// UDim2 size/position + AnchorPoint, UIPadding, UIListLayout, UIGridLayout,
// AutomaticSize, ScrollingFrame canvases (AutomaticCanvasSize, clipping,
// scroll bars), UIScale (scales around the element's AnchorPoint), ZIndex
// (Sibling), UICorner, UIStroke, UIGradient, borders, text wrapping and
// truncation. Things Roblox would load from its servers (thumbnails, avatar
// meshes, the top bar) are drawn as clearly labelled approximations.

/* global window, document */
import { renderViewport } from "./avatar.js";

const FAMILY = '"PreviewSans", sans-serif';
const FONT_WEIGHT = {
  BuilderSans: 400,
  BuilderSansMedium: 500,
  BuilderSansBold: 700,
  BuilderSansExtraBold: 800,
  Gotham: 400,
  GothamMedium: 500,
  GothamBold: 700,
  GothamBlack: 800,
  SourceSans: 400,
  SourceSansSemibold: 600,
  SourceSansBold: 700,
  SourceSansLight: 300,
  Arial: 400,
  ArialBold: 700,
  Legacy: 400,
  Roboto: 400,
  Montserrat: 500,
};
const GUI = new Set([
  "Frame",
  "TextLabel",
  "TextButton",
  "TextBox",
  "ImageLabel",
  "ImageButton",
  "ScrollingFrame",
  "ViewportFrame",
  "CanvasGroup",
]);
const TEXT = new Set(["TextLabel", "TextButton", "TextBox"]);
const ROBUX = "";
const ROBUX_EM = 0.9; // width of the Robux glyph, in em

const stage = document.getElementById("stage");
let warnings = [];
let pending = [];
let dpr = 1;

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------
const comp = (node, cls) => node.k.find((k) => k.c === cls);
const rgba = (c, transparency = 0) =>
  `rgba(${Math.round(c[0] * 255)},${Math.round(c[1] * 255)},${Math.round(c[2] * 255)},${Math.max(0, Math.min(1, 1 - transparency))})`;
const ud = (u, size) => u[0] * size + u[1];
const pathOf = (node, parentPath) => `${parentPath}.${node.p.Name}`;

function el(parent, cls = "g") {
  const d = document.createElement("div");
  d.className = cls;
  parent.appendChild(d);
  return d;
}
function place(d, r) {
  d.style.left = `${r.x}px`;
  d.style.top = `${r.y}px`;
  d.style.width = `${Math.max(0, r.w)}px`;
  d.style.height = `${Math.max(0, r.h)}px`;
}
function note(parent, text, style = {}) {
  const n = el(parent, "note");
  n.textContent = text;
  Object.assign(n.style, style);
  return n;
}

// ---------------------------------------------------------------------------
// text metrics (canvas measureText with the same font the DOM uses)
// ---------------------------------------------------------------------------
const mctx = document.createElement("canvas").getContext("2d");
const fontCss = (p, size) => `${FONT_WEIGHT[p.Font] ?? 400} ${size}px ${FAMILY}`;
function measure(text, p, size) {
  mctx.font = fontCss(p, size);
  let w = 0;
  const parts = text.split(ROBUX);
  for (const part of parts) w += mctx.measureText(part).width;
  return w + (parts.length - 1) * ROBUX_EM * size;
}
function truncate(line, p, size, maxW) {
  if (measure(line, p, size) <= maxW) return line;
  const chars = Array.from(line);
  while (chars.length && measure(chars.join("") + "...", p, size) > maxW) chars.pop();
  return chars.join("").trimEnd() + "...";
}
function wrap(text, p, size, maxW) {
  const lines = [];
  for (const para of text.split("\n")) {
    let line = "";
    for (const tok of para.split(/(\s+)/)) {
      if (!tok) continue;
      const test = line + tok;
      if (line.trim() === "" || measure(test, p, size) <= maxW) line = test;
      else {
        lines.push(line.trimEnd());
        line = tok.trimStart();
      }
      // a single word longer than the box is broken by characters
      while (measure(line, p, size) > maxW && Array.from(line).length > 1) {
        const chars = Array.from(line);
        let cut = chars.length - 1;
        while (cut > 1 && measure(chars.slice(0, cut).join(""), p, size) > maxW) cut--;
        lines.push(chars.slice(0, cut).join(""));
        line = chars.slice(cut).join("");
      }
    }
    lines.push(line);
  }
  return lines;
}

// Lays out a text object's string inside `box` ({w,h}); returns lines + size.
// `cons` is an optional UITextSizeConstraint ({MinTextSize, MaxTextSize}).
function textLayout(p, box, text, cons) {
  const minS = cons ? cons.MinTextSize : 1;
  const maxS = cons ? cons.MaxTextSize : 100;
  let size = Math.min(Math.max(p.TextSize, minS), maxS);
  const wrapped = p.TextWrapped || p.TextScaled;
  const lh = (s) => s * (p.LineHeight || 1);
  const fits = (s) => {
    const lines = wrapped ? wrap(text, p, s, box.w) : text.split("\n");
    const w = Math.max(0, ...lines.map((l) => measure(l, p, s)));
    return {
      lines,
      w,
      h: lines.length * lh(s),
      ok: w <= box.w + 0.5 && lines.length * lh(s) <= box.h + 0.5,
    };
  };
  if (p.TextScaled) {
    let lo = minS,
      hi = maxS;
    while (lo < hi) {
      const mid = Math.ceil((lo + hi) / 2);
      if (fits(mid).ok) lo = mid;
      else hi = mid - 1;
    }
    size = lo;
  }
  let { lines, w } = fits(size);
  let truncated = false;
  if (p.TextTruncate !== "None") {
    if (wrapped) {
      const maxLines = Math.max(1, Math.floor((box.h + 0.5) / lh(size)));
      if (lines.length > maxLines) {
        const rest = lines.slice(maxLines - 1).join(" ");
        lines = [...lines.slice(0, maxLines - 1), truncate(rest, p, size, box.w)];
        truncated = true;
      }
    } else {
      lines = lines.map((l) => {
        const t = truncate(l, p, size, box.w);
        if (t !== l) truncated = true;
        return t;
      });
    }
    w = Math.max(0, ...lines.map((l) => measure(l, p, size)));
  }
  return { lines, size, w, h: lines.length * lh(size), lineH: lh(size), truncated };
}

const ROBUX_SVG =
  '<svg class="robux" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linejoin="round">' +
  '<path d="M12 2.6 20.2 7.3v9.4L12 21.4 3.8 16.7V7.3Z"/><rect x="9" y="9" width="6" height="6" rx="0.6" fill="currentColor" stroke="none"/></svg>';

function drawText(parent, node, padRect) {
  const p = node.p;
  const isPlaceholder = node.c === "TextBox" && p.Text === "";
  const text = isPlaceholder ? p.PlaceholderText : p.Text;
  if (!text) return null;
  const layout = textLayout(p, padRect, text, comp(node, "UITextSizeConstraint")?.p);
  const color = isPlaceholder ? p.PlaceholderColor3 : p.TextColor3;
  const y0 =
    p.TextYAlignment === "Top"
      ? 0
      : p.TextYAlignment === "Bottom"
        ? padRect.h - layout.h
        : (padRect.h - layout.h) / 2;
  layout.lines.forEach((line, i) => {
    const lw = measure(line, p, layout.size);
    const x0 =
      p.TextXAlignment === "Left"
        ? 0
        : p.TextXAlignment === "Right"
          ? padRect.w - lw
          : (padRect.w - lw) / 2;
    const t = el(parent, "t");
    t.style.left = `${padRect.x + x0}px`;
    t.style.top = `${padRect.y + y0 + i * layout.lineH}px`;
    t.style.height = `${layout.lineH}px`;
    t.style.lineHeight = `${layout.lineH}px`;
    t.style.font = fontCss(p, layout.size);
    t.style.color = rgba(color, p.TextTransparency);
    if (p.TextStrokeTransparency < 1)
      t.style.webkitTextStroke = `1px ${rgba(p.TextStrokeColor3, p.TextStrokeTransparency)}`;
    const safe = line.replace(/[&<>]/g, (c) => `&#${c.charCodeAt(0)};`);
    t.innerHTML = safe.split(ROBUX).join(ROBUX_SVG);
  });
  return layout;
}

// ---------------------------------------------------------------------------
// layout
// ---------------------------------------------------------------------------
function paddingOf(node, w, h) {
  const pad = comp(node, "UIPadding");
  if (!pad) return { l: 0, r: 0, t: 0, b: 0 };
  return {
    l: ud(pad.p.PaddingLeft, w),
    r: ud(pad.p.PaddingRight, w),
    t: ud(pad.p.PaddingTop, h),
    b: ud(pad.p.PaddingBottom, h),
  };
}

// Size before AutomaticSize, relative to the parent's content box.
function baseSize(node, content) {
  const s = node.p.Size;
  return { w: ud([s[0], s[1]], content.w), h: ud([s[2], s[3]], content.h) };
}

// AutomaticSize: grow to fit text and children (Size acts as the minimum).
function autoSize(node, size) {
  const mode = node.p.AutomaticSize;
  if (!mode || mode === "None") return size;
  const pad = paddingOf(node, size.w, size.h);
  let cw = 0,
    ch = 0;
  if (TEXT.has(node.c)) {
    const p = node.p;
    const text = node.c === "TextBox" && p.Text === "" ? p.PlaceholderText : p.Text;
    const maxW = mode === "Y" ? size.w - pad.l - pad.r : 1e9;
    const lines = p.TextWrapped ? wrap(text, p, p.TextSize, maxW) : text.split("\n");
    cw = Math.max(0, ...lines.map((l) => measure(l, p, p.TextSize)));
    ch = lines.length * p.TextSize * (p.LineHeight || 1);
  }
  const inner = { x: 0, y: 0, w: size.w - pad.l - pad.r, h: size.h - pad.t - pad.b };
  const { contentSize } = layoutChildren(node, inner);
  cw = Math.max(cw, contentSize.w);
  ch = Math.max(ch, contentSize.h);
  return {
    w: mode === "X" || mode === "XY" ? Math.max(size.w, cw + pad.l + pad.r) : size.w,
    h: mode === "Y" || mode === "XY" ? Math.max(size.h, ch + pad.t + pad.b) : size.h,
  };
}

const byOrder = (sortOrder) => (a, b) =>
  sortOrder === "Name"
    ? a.node.p.Name.localeCompare(b.node.p.Name) || a.i - b.i
    : a.node.p.LayoutOrder - b.node.p.LayoutOrder || a.i - b.i;

function arrangeList(list, items, content) {
  const p = list.p;
  const horizontal = p.FillDirection === "Horizontal";
  const gap = ud(p.Padding, horizontal ? content.w : content.h);
  items.sort(byOrder(p.SortOrder));
  const main =
    items.reduce((s, it) => s + (horizontal ? it.size.w : it.size.h), 0) +
    gap * Math.max(0, items.length - 1);
  const cross = Math.max(0, ...items.map((it) => (horizontal ? it.size.h : it.size.w)));
  const align = (kind, total, avail) =>
    kind === "Center"
      ? (avail - total) / 2
      : kind === "Right" || kind === "Bottom"
        ? avail - total
        : 0;
  let cursor = horizontal
    ? align(p.HorizontalAlignment, main, content.w)
    : align(p.VerticalAlignment, main, content.h);
  for (const it of items) {
    if (horizontal) {
      it.pos = {
        x: content.x + cursor,
        y: content.y + align(p.VerticalAlignment, it.size.h, content.h),
      };
      cursor += it.size.w + gap;
    } else {
      it.pos = {
        x: content.x + align(p.HorizontalAlignment, it.size.w, content.w),
        y: content.y + cursor,
      };
      cursor += it.size.h + gap;
    }
  }
  return horizontal ? { w: main, h: cross } : { w: cross, h: main };
}

function arrangeGrid(grid, items, content) {
  const p = grid.p;
  const cell = {
    w: ud([p.CellSize[0], p.CellSize[1]], content.w),
    h: ud([p.CellSize[2], p.CellSize[3]], content.h),
  };
  const gap = {
    w: ud([p.CellPadding[0], p.CellPadding[1]], content.w),
    h: ud([p.CellPadding[2], p.CellPadding[3]], content.h),
  };
  items.sort(byOrder(p.SortOrder));
  const horizontal = p.FillDirection !== "Vertical";
  let perLine = horizontal
    ? Math.floor((content.w + gap.w) / (cell.w + gap.w))
    : Math.floor((content.h + gap.h) / (cell.h + gap.h));
  perLine = Math.max(
    1,
    p.FillDirectionMaxCells > 0 ? Math.min(perLine, p.FillDirectionMaxCells) : perLine,
  );
  const n = items.length;
  const cols = horizontal ? Math.min(perLine, n) : Math.ceil(n / perLine);
  const rows = horizontal ? Math.ceil(n / perLine) : Math.min(perLine, n);
  const blockW = cols * cell.w + Math.max(0, cols - 1) * gap.w;
  const blockH = rows * cell.h + Math.max(0, rows - 1) * gap.h;
  const x0 =
    p.HorizontalAlignment === "Center"
      ? (content.w - blockW) / 2
      : p.HorizontalAlignment === "Right"
        ? content.w - blockW
        : 0;
  const y0 =
    p.VerticalAlignment === "Center"
      ? (content.h - blockH) / 2
      : p.VerticalAlignment === "Bottom"
        ? content.h - blockH
        : 0;
  items.forEach((it, i) => {
    const col = horizontal ? i % perLine : Math.floor(i / perLine);
    const row = horizontal ? Math.floor(i / perLine) : i % perLine;
    it.size = { ...cell };
    it.pos = {
      x: content.x + x0 + col * (cell.w + gap.w),
      y: content.y + y0 + row * (cell.h + gap.h),
    };
  });
  return { w: n ? blockW : 0, h: n ? blockH : 0 };
}

// Computes rects for the visible GUI children of `node` inside `content`.
function layoutChildren(node, content) {
  const items = node.k
    .map((k, i) => ({ node: k, i }))
    .filter((it) => GUI.has(it.node.c) && it.node.p.Visible);
  const list = comp(node, "UIListLayout");
  const grid = comp(node, "UIGridLayout");
  for (const it of items) it.size = autoSize(it.node, baseSize(it.node, content));
  let contentSize;
  if (grid) contentSize = arrangeGrid(grid, items, content);
  else if (list) contentSize = arrangeList(list, items, content);
  else {
    let w = 0,
      h = 0;
    for (const it of items) {
      const P = it.node.p.Position,
        A = it.node.p.AnchorPoint;
      it.pos = {
        x: content.x + ud([P[0], P[1]], content.w) - A[0] * it.size.w,
        y: content.y + ud([P[2], P[3]], content.h) - A[1] * it.size.h,
      };
      w = Math.max(w, it.pos.x - content.x + it.size.w);
      h = Math.max(h, it.pos.y - content.y + it.size.h);
    }
    contentSize = { w, h };
  }
  return { items, contentSize };
}

// ---------------------------------------------------------------------------
// drawing
// ---------------------------------------------------------------------------
function gradientCss(node, bg, bgT) {
  const g = comp(node, "UIGradient");
  if (!g || !g.p.Enabled) return null;
  // UIGradient MULTIPLIES the object's own color (as in Roblox).
  const tAt = (t) => {
    const ks = g.p.Transparency;
    for (let i = 0; i < ks.length - 1; i++)
      if (t >= ks[i][0] && t <= ks[i + 1][0]) {
        const f = (t - ks[i][0]) / (ks[i + 1][0] - ks[i][0] || 1);
        return ks[i][1] + (ks[i + 1][1] - ks[i][1]) * f;
      }
    return ks[ks.length - 1][1];
  };
  const stops = g.p.Color.map(([t, r, gg, b]) => {
    const tr = 1 - (1 - bgT) * (1 - tAt(t));
    return `${rgba([bg[0] * r, bg[1] * gg, bg[2] * b], tr)} ${t * 100}%`;
  });
  return `linear-gradient(${g.p.Rotation + 90}deg, ${stops.join(", ")})`;
}

function thumbPlaceholder(parent, node, rect, thumbs) {
  const p = node.p;
  const m = /^rbxthumb:\/\/type=(Asset|BundleThumbnail)&id=(\d+)&w=(\d+)&h=(\d+)/.exec(
    p.Image || "",
  );
  const side = Math.min(rect.w, rect.h);
  const box =
    p.ScaleType === "Fit" || p.ScaleType === "Crop"
      ? { w: side, h: side }
      : { w: rect.w, h: rect.h };
  const holder = el(parent);
  place(holder, { x: (rect.w - box.w) / 2, y: (rect.h - box.h) / 2, w: box.w, h: box.h });
  holder.style.opacity = String(1 - p.ImageTransparency);
  const real = m && thumbs[`${m[1] === "Asset" ? "Asset" : "Bundle"}:${m[2]}`];
  if (real) {
    const img = document.createElement("img");
    Object.assign(img.style, { width: "100%", height: "100%", objectFit: "contain" });
    img.src = real;
    holder.appendChild(img);
    return;
  }
  if (!p.Image) return;
  // Neutral generated placeholder: hue derived from the id, hanger icon.
  const id = m ? Number(m[2]) : p.Image.length;
  const hue = (id * 47) % 360;
  holder.innerHTML =
    `<svg viewBox="0 0 100 100" width="100%" height="100%"><defs><radialGradient id="g${id}" cx="50%" cy="45%" r="60%">` +
    `<stop offset="0" stop-color="hsl(${hue} 45% 55% / .55)"/><stop offset="1" stop-color="hsl(${hue} 45% 30% / 0)"/></radialGradient></defs>` +
    `<rect x="8" y="8" width="84" height="84" rx="10" fill="url(#g${id})"/>` +
    `<path d="M50 30a6 6 0 1 1 6 6c-3 0-6 2-6 5v3L24 62c-3 2-2 6 2 6h48c4 0 5-4 2-6L50 44" fill="none" stroke="hsl(${hue} 50% 82% / .85)" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/>` +
    `<text x="50" y="86" text-anchor="middle" font-family="monospace" font-size="7" fill="hsl(${hue} 30% 85% / .7)">${m ? (m[1] === "Asset" ? "asset" : "bundle") + " " + m[2] : "image"}</text></svg>`;
}

function collectParts(node, out = []) {
  if ((node.c === "Part" || node.c === "MeshPart") && node.p.Transparency < 1)
    out.push({
      name: node.p.Name,
      size: node.p.Size,
      cframe: node.p.CFrame,
      color: node.p.Color,
      approx: node.a?.PreviewApprox,
    });
  for (const k of node.k) collectParts(k, out);
  return out;
}

function drawViewport(d, node, rect, scale) {
  const canvas = document.createElement("canvas");
  canvas.className = "g";
  canvas.style.left = "0px";
  canvas.style.top = "0px";
  canvas.style.width = `${rect.w}px`;
  canvas.style.height = `${rect.h}px`;
  d.appendChild(canvas);
  const world = node.k.find((k) => k.c === "WorldModel") || node;
  const parts = collectParts(world);
  if (node.camera && parts.length) {
    pending.push(
      renderViewport(canvas, Math.round(rect.w * scale * dpr), Math.round(rect.h * scale * dpr), {
        parts,
        camera: { cframe: node.camera.p.CFrame, fov: node.camera.p.FieldOfView },
        ambient: node.p.Ambient,
        lightColor: node.p.LightColor,
        lightDirection: node.p.LightDirection,
      }),
    );
    if (rect.w >= 140 && rect.h >= 60)
      note(d, "avatar 3D aproximado", { right: "6px", top: "6px" });
  }
}

// Draws one GuiObject at `rect` (relative to `parentEl`) and its subtree.
function drawGui(node, parentEl, rect, ctx) {
  const p = node.p;
  const d = el(parentEl);
  place(d, rect);
  d.style.zIndex = String(p.ZIndex);
  d.dataset.path = ctx.path;
  if (ctx.inScroll) d.dataset.inscroll = "1";
  if (node.c === "TextButton" || node.c === "TextBox" || node.c === "ImageButton")
    d.dataset.input = "1";

  // UIScale: this object's own, plus one inherited from the ScreenGui for
  // top-level objects. Scales around the AnchorPoint, like Roblox.
  const scale = (comp(node, "UIScale")?.p.Scale ?? 1) * (ctx.extraScale ?? 1);
  if (scale !== 1) {
    d.style.transform = `scale(${scale})`;
    d.style.transformOrigin = `${p.AnchorPoint[0] * 100}% ${p.AnchorPoint[1] * 100}%`;
  }
  const totalScale = ctx.scale * scale;

  const corner = comp(node, "UICorner");
  if (corner) {
    const r = Math.min(
      ud(corner.p.CornerRadius, Math.min(rect.w, rect.h)),
      Math.min(rect.w, rect.h) / 2,
    );
    d.style.borderRadius = `${r}px`;
  }
  const bgT = p.BackgroundTransparency;
  if (bgT < 1) {
    d.style.background =
      gradientCss(node, p.BackgroundColor3, bgT) || rgba(p.BackgroundColor3, bgT);
  }
  const shadows = [];
  const stroke = node.k.find((k) => k.c === "UIStroke" && k.p.Enabled);
  if (stroke && (stroke.p.ApplyStrokeMode === "Border" || !TEXT.has(node.c)))
    shadows.push(`0 0 0 ${stroke.p.Thickness}px ${rgba(stroke.p.Color, stroke.p.Transparency)}`);
  if (!corner && p.BorderSizePixel > 0 && bgT < 1)
    shadows.push(`0 0 0 ${p.BorderSizePixel}px ${rgba(p.BorderColor3, bgT)}`);
  if (shadows.length) d.style.boxShadow = shadows.join(", ");

  const pad = paddingOf(node, rect.w, rect.h);
  const padRect = { x: pad.l, y: pad.t, w: rect.w - pad.l - pad.r, h: rect.h - pad.t - pad.b };

  if (TEXT.has(node.c)) {
    const layout = drawText(d, node, padRect);
    if (stroke && stroke.p.ApplyStrokeMode === "Contextual")
      d.style.webkitTextStroke = `${stroke.p.Thickness}px ${rgba(stroke.p.Color, stroke.p.Transparency)}`;
    if (
      layout &&
      !p.TextWrapped &&
      !p.TextScaled &&
      p.TextTruncate === "None" &&
      layout.w > padRect.w + 1
    )
      warnings.push(
        `text overflows its box: ${ctx.path} "${p.Text}" needs ${Math.ceil(layout.w)}px, has ${Math.floor(padRect.w)}px`,
      );
    if (layout?.truncated && ctx.reportTruncation)
      warnings.push(`text truncated: ${ctx.path} "${p.Text}"`);
  }
  if (node.c === "ImageLabel" || node.c === "ImageButton")
    thumbPlaceholder(d, node, rect, ctx.thumbs);
  if (node.c === "ViewportFrame") drawViewport(d, node, rect, totalScale);

  let host = d;
  let content = padRect;
  if (node.c === "ScrollingFrame") {
    d.style.overflow = "hidden";
    const winW = rect.w,
      winH = rect.h;
    const cs = p.CanvasSize;
    let cw = Math.max(winW, ud([cs[0], cs[1]], winW));
    let ch = Math.max(winH, ud([cs[2], cs[3]], winH));
    const auto = p.AutomaticCanvasSize;
    const cpad = paddingOf(node, cw, ch);
    const first = layoutChildren(node, {
      x: cpad.l,
      y: cpad.t,
      w: cw - cpad.l - cpad.r,
      h: ch - cpad.t - cpad.b,
    });
    if (auto === "X" || auto === "XY") cw = Math.max(winW, first.contentSize.w + cpad.l + cpad.r);
    if (auto === "Y" || auto === "XY") ch = Math.max(winH, first.contentSize.h + cpad.t + cpad.b);
    host = el(d);
    place(host, { x: -p.CanvasPosition[0], y: -p.CanvasPosition[1], w: cw, h: ch });
    content = { x: cpad.l, y: cpad.t, w: cw - cpad.l - cpad.r, h: ch - cpad.t - cpad.b };
    // scroll bars (overlay; VerticalScrollBarInset = None)
    const t = p.ScrollBarThickness;
    const bar = (r) => {
      const b = el(d);
      place(b, r);
      b.style.zIndex = "99999";
      b.style.borderRadius = `${t / 2}px`;
      b.style.background = rgba(p.ScrollBarImageColor3, p.ScrollBarImageTransparency);
    };
    if (t > 0 && ch > winH + 0.5 && p.ScrollingDirection !== "X")
      bar({ x: winW - t, y: (p.CanvasPosition[1] / ch) * winH, w: t, h: (winH * winH) / ch });
    if (t > 0 && cw > winW + 0.5 && p.ScrollingDirection !== "Y")
      bar({ x: (p.CanvasPosition[0] / cw) * winW, y: winH - t, w: (winW * winW) / cw, h: t });
  } else if (p.ClipsDescendants) {
    d.style.overflow = "hidden";
  }

  const { items } = layoutChildren(node, content);
  items.sort((a, b) => a.node.p.ZIndex - b.node.p.ZIndex || a.i - b.i);
  for (const it of items)
    drawGui(
      it.node,
      host,
      { ...it.pos, ...it.size },
      {
        ...ctx,
        extraScale: 1,
        scale: totalScale,
        path: pathOf(it.node, ctx.path),
        inScroll: ctx.inScroll || node.c === "ScrollingFrame",
      },
    );
  return d;
}

// ---------------------------------------------------------------------------
// scene
// ---------------------------------------------------------------------------
function insetsFor(screenGui, vp) {
  const i = vp.insets;
  switch (screenGui.p.ScreenInsets) {
    case "None":
      return { top: 0, bottom: 0, left: 0, right: 0 };
    case "DeviceSafeInsets":
      return { ...i, top: Math.max(0, i.top - 58) };
    default:
      return i; // CoreUISafeInsets / TopbarSafeInsets
  }
}

function drawChrome() {
  // Stand-in for the 3D world behind the UI (not rendered).
  stage.style.background =
    "linear-gradient(180deg, #4b6584 0%, #8ea6bd 52%, #55704b 52.2%, #3a4f33 100%)";
  const w = note(stage, "mundo 3D não renderizado", { left: "8px", bottom: "8px", opacity: "0.8" });
  w.style.zIndex = "0";
}

function drawTopbar(vp) {
  // Roblox CoreGui top bar (drawn above the game UI) – approximation.
  const top = vp.insets.top - 58;
  const bar = el(stage);
  place(bar, { x: 12 + vp.insets.left, y: top + 7, w: 96, h: 44 });
  Object.assign(bar.style, {
    zIndex: "200000",
    borderRadius: "22px",
    background: "rgba(18,18,21,.72)",
    color: "#fff",
    font: "600 18px/44px sans-serif",
    textAlign: "center",
    letterSpacing: "14px",
  });
  bar.textContent = "☰⋯";
  note(stage, "barra do Roblox (aprox.)", {
    left: `${116 + vp.insets.left}px`,
    top: `${top + 21}px`,
    zIndex: "200001",
  });
  if (vp.name.startsWith("phone") || vp.name.startsWith("tablet")) {
    const portrait = vp.h > vp.w;
    const isl = el(stage);
    Object.assign(isl.style, { zIndex: "200000", background: "#000", borderRadius: "20px" });
    if (vp.name.startsWith("phone"))
      place(
        isl,
        portrait
          ? { x: vp.w / 2 - 62, y: 11, w: 124, h: 36 }
          : { x: 11, y: vp.h / 2 - 62, w: 36, h: 124 },
      );
    const home = el(stage);
    Object.assign(home.style, {
      zIndex: "200000",
      background: "rgba(255,255,255,.85)",
      borderRadius: "3px",
    });
    place(home, { x: vp.w / 2 - 67, y: vp.h - 9, w: 134, h: 5 });
  }
}

window.renderScene = async (scene, vp, thumbs = {}) => {
  window.sceneDone = false;
  stage.innerHTML = "";
  warnings = [];
  pending = [];
  dpr = window.devicePixelRatio || 1;
  drawChrome();
  for (const gui of scene.guis) {
    if (!gui.p.Enabled) continue;
    const ins = insetsFor(gui, vp);
    const root = el(stage);
    const rect = {
      x: ins.left,
      y: ins.top,
      w: vp.w - ins.left - ins.right,
      h: vp.h - ins.top - ins.bottom,
    };
    place(root, rect);
    root.style.zIndex = String(1 + gui.p.DisplayOrder);
    if (gui.p.ClipToDeviceSafeArea) root.style.overflow = "hidden";
    const uiScale = comp(gui, "UIScale")?.p.Scale ?? 1;
    const { items } = layoutChildren(gui, { x: 0, y: 0, w: rect.w, h: rect.h });
    items.sort((a, b) => a.node.p.ZIndex - b.node.p.ZIndex || a.i - b.i);
    for (const it of items)
      drawGui(
        it.node,
        root,
        { ...it.pos, ...it.size },
        { thumbs, scale: 1, extraScale: uiScale, path: `${gui.p.Name}.${it.node.p.Name}` },
      );
  }
  drawTopbar(vp);
  await Promise.all(pending);
  // Report objects pushed off-screen (the first offender of each chain only;
  // content inside ScrollingFrames is expected to overflow).
  const reported = new Set();
  for (const n of stage.querySelectorAll("[data-path]:not([data-inscroll])")) {
    const r = n.getBoundingClientRect();
    if (r.width < 1 || r.height < 1) continue;
    let a = n.parentElement?.closest("[data-path]");
    while (a && !reported.has(a)) a = a.parentElement?.closest("[data-path]");
    if (a) continue;
    if (r.right > vp.w + 1 || r.bottom > vp.h + 1 || r.left < -1 || r.top < -1) {
      reported.add(n);
      warnings.push(
        `off-screen: ${n.dataset.path} at (${Math.round(r.left)},${Math.round(r.top)}) ${Math.round(r.width)}×${Math.round(r.height)} on a ${vp.w}×${vp.h} screen`,
      );
    }
  }
  // Report interactive objects (buttons / text boxes) that overlap each other.
  const inputs = [...stage.querySelectorAll("[data-input]")].map((n) => ({
    n,
    r: n.getBoundingClientRect(),
  }));
  for (let i = 0; i < inputs.length; i++)
    for (let j = i + 1; j < inputs.length; j++) {
      const a = inputs[i],
        b = inputs[j];
      if (a.n.contains(b.n) || b.n.contains(a.n)) continue;
      const w = Math.min(a.r.right, b.r.right) - Math.max(a.r.left, b.r.left);
      const h = Math.min(a.r.bottom, b.r.bottom) - Math.max(a.r.top, b.r.top);
      if (w > 1 && h > 1)
        warnings.push(
          `overlap: ${a.n.dataset.path} and ${b.n.dataset.path} overlap by ${Math.round(w)}×${Math.round(h)}px`,
        );
    }
  // Collapse per-card duplicates: Grid.A9100001.Try -> Grid.<card>.Try
  const counts = new Map();
  for (const w of warnings) {
    const k = w.replace(/\.[AB]\d{3,}\./g, ".<card>.");
    counts.set(k, (counts.get(k) || 0) + 1);
  }
  window.sceneWarnings = [...counts].map(([k, n]) => (n > 1 ? `${k} (×${n})` : k));
  window.sceneDone = true;
};

await document.fonts.load(`400 16px "PreviewSans"`);
await Promise.all([500, 700, 800].map((w) => document.fonts.load(`${w} 16px "PreviewSans"`)));
window.previewReady = true;
