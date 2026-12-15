import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

function findEndOfCentralDirectory(buf) {
  const minOffset = Math.max(0, buf.length - 65557);
  for (let i = buf.length - 22; i >= minOffset; i -= 1) {
    if (buf.readUInt32LE(i) === 0x06054b50) {
      return i;
    }
  }
  throw new Error("Invalid ZIP archive: End of Central Directory record missing.");
}

export function isSafeArchiveEntryPath(rawEntry, allowedRootPrefix = null) {
  if (!rawEntry || typeof rawEntry !== "string" || rawEntry.includes("\0")) {
    return false;
  }
  const normalized = rawEntry.replace(/\\/g, "/");
  if (normalized.startsWith("/") || /^[a-zA-Z]:/.test(normalized)) {
    return false;
  }
  const segments = normalized.split("/").filter((s) => s.length > 0);
  if (segments.length === 0 || segments.some((s) => s === "." || s === "..")) {
    return false;
  }
  if (allowedRootPrefix) {
    const cleanRoot = allowedRootPrefix.replace(/\/+$/, "");
    return segments[0] === cleanRoot;
  }
  return true;
}

export function listZipEntries(zipBuffer) {
  const eocdOffset = findEndOfCentralDirectory(zipBuffer);
  const entryCount = zipBuffer.readUInt16LE(eocdOffset + 10);
  const cdSize = zipBuffer.readUInt32LE(eocdOffset + 12);
  const cdOffset = zipBuffer.readUInt32LE(eocdOffset + 16);
  if (cdOffset + cdSize > eocdOffset) {
    throw new Error("Corrupted ZIP central directory bounds.");
  }

  const entries = [];
  let ptr = cdOffset;
  for (let i = 0; i < entryCount; i += 1) {
    if (ptr + 46 > zipBuffer.length || zipBuffer.readUInt32LE(ptr) !== 0x02014b50) {
      throw new Error("Corrupted ZIP central directory header.");
    }
    const compressionMethod = zipBuffer.readUInt16LE(ptr + 10);
    const compressedSize = zipBuffer.readUInt32LE(ptr + 20);
    const uncompressedSize = zipBuffer.readUInt32LE(ptr + 24);
    const nameLen = zipBuffer.readUInt16LE(ptr + 28);
    const extraLen = zipBuffer.readUInt16LE(ptr + 30);
    const commentLen = zipBuffer.readUInt16LE(ptr + 32);
    const externalAttrs = zipBuffer.readUInt32LE(ptr + 38);
    const localHeaderOffset = zipBuffer.readUInt32LE(ptr + 42);

    const name = zipBuffer.subarray(ptr + 46, ptr + 46 + nameLen).toString("utf8");
    const unixMode = (externalAttrs >>> 16) & 0xf000;
    const isSymlink = unixMode === 0xa000;

    entries.push({
      name,
      compressionMethod,
      compressedSize,
      uncompressedSize,
      localHeaderOffset,
      isDirectory: name.endsWith("/"),
      isSymlink,
    });
    ptr += 46 + nameLen + extraLen + commentLen;
  }
  return entries;
}

export function extractSafeZipBuffer(zipBuffer, destDir, { allowedRootPrefix = null, maxTotalBytes = 150_000_000 } = {}) {
  const entries = listZipEntries(zipBuffer);
  if (entries.length === 0) {
    throw new Error("ZIP archive is empty.");
  }

  let totalBytes = 0;
  for (const entry of entries) {
    if (entry.isSymlink) {
      throw new Error(`Unsafe symlink rejected in ZIP archive: ${entry.name}`);
    }
    if (!isSafeArchiveEntryPath(entry.name, allowedRootPrefix)) {
      throw new Error(`Unsafe ZIP entry rejected: ${entry.name}`);
    }
    totalBytes += entry.uncompressedSize;
    if (totalBytes > maxTotalBytes) {
      throw new Error("ZIP archive exceeds maximum allowed unpacked size.");
    }
  }

  const resolvedDest = path.resolve(destDir);
  fs.mkdirSync(resolvedDest, { recursive: true });

  for (const entry of entries) {
    const cleanRel = entry.name.replace(/\\/g, "/").replace(/\/+$/, "");
    const targetPath = path.resolve(resolvedDest, cleanRel);
    if (!targetPath.startsWith(resolvedDest + path.sep) && targetPath !== resolvedDest) {
      throw new Error(`Path traversal rejected: ${entry.name}`);
    }

    if (entry.isDirectory) {
      fs.mkdirSync(targetPath, { recursive: true });
      continue;
    }

    const lh = entry.localHeaderOffset;
    if (lh + 30 > zipBuffer.length || zipBuffer.readUInt32LE(lh) !== 0x04034b50) {
      throw new Error(`Invalid ZIP local file header for ${entry.name}`);
    }
    const lhNameLen = zipBuffer.readUInt16LE(lh + 26);
    const lhExtraLen = zipBuffer.readUInt16LE(lh + 28);
    const dataStart = lh + 30 + lhNameLen + lhExtraLen;
    const dataEnd = dataStart + entry.compressedSize;
    if (dataEnd > zipBuffer.length) {
      throw new Error(`Truncated ZIP entry payload for ${entry.name}`);
    }

    const compressed = zipBuffer.subarray(dataStart, dataEnd);
    let content;
    if (entry.compressionMethod === 0) {
      content = compressed;
    } else if (entry.compressionMethod === 8) {
      content = zlib.inflateRawSync(compressed);
    } else {
      throw new Error(`Unsupported ZIP compression method (${entry.compressionMethod}) for ${entry.name}`);
    }

    if (content.length !== entry.uncompressedSize) {
      throw new Error(`Size mismatch while unpacking ${entry.name}`);
    }

    fs.mkdirSync(path.dirname(targetPath), { recursive: true });
    fs.writeFileSync(targetPath, content);
  }

  return entries.map((e) => e.name);
}
