// Fabrique site/icon-180/192/512.png à partir de design/logo.svg : node design/logo.mjs (Playwright ; CHROME=chemin du navigateur au besoin)
import { readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
const { chromium } = createRequire(import.meta.url)("playwright");
const svg = readFileSync(new URL("./logo.svg", import.meta.url), "utf8");
const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : {});
for (const n of [180, 192, 512]) {
  const p = await b.newPage({ viewport: { width: n, height: n } });
  await p.setContent(`<style>*{margin:0}svg{display:block;width:${n}px;height:${n}px}</style>${svg}`);
  writeFileSync(new URL(`../site/icon-${n}.png`, import.meta.url), await p.screenshot());
}
await b.close();
