"use strict";

function openFilesystem(img) {
  const bs = 512;
  const u32 = offset => {
    if (offset < 0 || offset + 4 > img.length) throw new Error("invalid filesystem offset");
    return Buffer.from(img.buffer, img.byteOffset + offset, 4).readUInt32LE();
  };
  const inodeStart = u32(bs + 20) * bs;
  const inodeCount = u32(bs + 24);
  function readInode(number) {
    if (number < 1 || number >= inodeCount) throw new Error("invalid filesystem inode");
    const base = inodeStart + number * 64;
    const size = u32(base + 4);
    if (size > img.length) throw new Error("invalid filesystem file size");
    const result = Buffer.alloc(size);
    for (let block = 0, off = 0; off < size; block++, off += bs) {
      let ptr;
      if (block < 3) ptr = u32(base + 8 + block * 4);
      else if (block < 131) {
        const ind = u32(base + 20);
        ptr = ind && u32((ind - 1) * bs + (block - 3) * 4);
      } else {
        throw new Error("bootstrap file exceeds reader limit");
      }
      if (!ptr || ptr * bs > img.length) throw new Error("invalid bootstrap file block");
      result.set(img.subarray((ptr - 1) * bs, (ptr - 1) * bs + Math.min(bs, size - off)), off);
    }
    return result;
  }
  function resolve(path) {
    let ino = 1;
    for (const name of path.split("/").filter(Boolean)) {
      const dir = readInode(ino);
      ino = 0;
      for (let i = 0; i + 32 <= dir.length; i += 32) {
        if (dir.subarray(i + 4, i + 4 + dir[i]).toString("ascii") === name) {
          ino = dir[i + 2] | dir[i + 3] << 8;
          break;
        }
      }
      if (!ino) throw new Error(`missing ${name} in bootstrap image`);
    }
    return ino;
  }
  return { u32, inodeStart, readInode, resolve };
}

function readFile(img, path) {
  const fs = openFilesystem(img);
  return fs.readInode(fs.resolve(path));
}

function statFile(img, path) {
  const fs = openFilesystem(img);
  const inode = fs.resolve(path);
  const base = fs.inodeStart + inode * 64;
  return { inode, size: fs.u32(base + 4), mtime: fs.u32(base + 32) };
}

module.exports = { readFile, statFile };
