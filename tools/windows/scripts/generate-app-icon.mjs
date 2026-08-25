#!/usr/bin/env node

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const windowsWorkspace = path.resolve(scriptDirectory, "..");
const repository = path.resolve(windowsWorkspace, "../..");
const source = path.join(
  repository,
  "Sources/FarframeRDP/AppIcon.icon/Assets/Icon.png",
);
const output = path.join(windowsWorkspace, "assets/farframe-tools.ico");
const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
const temporaryDirectory = fs.mkdtempSync(
  path.join(os.tmpdir(), "farframe-tools-icon-"),
);

try {
  const images = sizes.map((size) => {
    const destination = path.join(temporaryDirectory, `${size}.png`);
    const conversion = spawnSync(
      "/usr/bin/sips",
      ["-z", `${size}`, `${size}`, source, "--out", destination],
      { encoding: "utf8" },
    );
    if (conversion.status !== 0) {
      throw new Error(conversion.stderr || `sips failed for ${size}x${size}`);
    }
    return { size, data: fs.readFileSync(destination) };
  });

  const headerSize = 6 + images.length * 16;
  const header = Buffer.alloc(headerSize);
  header.writeUInt16LE(0, 0);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(images.length, 4);
  let offset = headerSize;
  images.forEach(({ size, data }, index) => {
    const entry = 6 + index * 16;
    header.writeUInt8(size === 256 ? 0 : size, entry);
    header.writeUInt8(size === 256 ? 0 : size, entry + 1);
    header.writeUInt16LE(0, entry + 2);
    header.writeUInt16LE(1, entry + 4);
    header.writeUInt16LE(32, entry + 6);
    header.writeUInt32LE(data.length, entry + 8);
    header.writeUInt32LE(offset, entry + 12);
    offset += data.length;
  });
  fs.writeFileSync(
    output,
    Buffer.concat([header, ...images.map(({ data }) => data)]),
  );
  process.stdout.write(`Generated ${output}\n`);
} finally {
  fs.rmSync(temporaryDirectory, { recursive: true, force: true });
}
