/** Pure-JS binary Garmin FIT v2.0 Course encoder (for FR265 PersistedContent / native navigation). */

import { haversineM } from "./geo.mjs";

const FIT_EPOCH_UNIX = 631065600; // 1989-12-31T00:00:00Z
const SEMICIRCLE_SCALE = 2147483648.0 / 180.0;

const CRC_TABLE = [
  0x0000, 0xcc01, 0xd801, 0x1400, 0xf001, 0x3c00, 0x2800, 0xe401,
  0xa001, 0x6c00, 0x7800, 0xb401, 0x5000, 0x9c01, 0x8801, 0x4400,
];

export function fitCrc16(bytes, start = 0, end = bytes.length) {
  let crc = 0;
  for (let i = start; i < end; i++) {
    const b = bytes[i];
    let tmp = CRC_TABLE[crc & 0xf];
    crc = (crc >> 4) & 0x0fff;
    crc = crc ^ tmp ^ CRC_TABLE[b & 0xf];
    tmp = CRC_TABLE[crc & 0xf];
    crc = (crc >> 4) & 0x0fff;
    crc = crc ^ tmp ^ CRC_TABLE[(b >> 4) & 0xf];
  }
  return crc & 0xffff;
}

function degToSemicircles(deg) {
  return Math.round(deg * SEMICIRCLE_SCALE) | 0;
}

function encodeUtf8Fixed(str, byteLen) {
  const encoded = new TextEncoder().encode(str || "");
  const out = new Uint8Array(byteLen);
  out.set(encoded.subarray(0, byteLen - 1));
  return out;
}

class ByteBuf {
  constructor() {
    this.chunks = [];
    this.length = 0;
  }
  u8(v) {
    this.chunks.push(Uint8Array.of(v & 0xff));
    this.length += 1;
  }
  u16(v) {
    const b = new Uint8Array(2);
    new DataView(b.buffer).setUint16(0, v >>> 0, true);
    this.chunks.push(b);
    this.length += 2;
  }
  u32(v) {
    const b = new Uint8Array(4);
    new DataView(b.buffer).setUint32(0, v >>> 0, true);
    this.chunks.push(b);
    this.length += 4;
  }
  i32(v) {
    const b = new Uint8Array(4);
    new DataView(b.buffer).setInt32(0, v | 0, true);
    this.chunks.push(b);
    this.length += 4;
  }
  bytes(arr) {
    this.chunks.push(arr);
    this.length += arr.length;
  }
  toUint8Array() {
    const out = new Uint8Array(this.length);
    let offset = 0;
    for (const c of this.chunks) {
      out.set(c, offset);
      offset += c.length;
    }
    return out;
  }
}

// FIT base types
const T_ENUM = 0x00;
const T_STRING = 0x07;
const T_UINT16 = 0x84;
const T_SINT32 = 0x85;
const T_UINT32 = 0x86;
const T_UINT32Z = 0x8c;

function writeDef(buf, localNum, globalMesgNum, fields) {
  buf.u8(0x40 | (localNum & 0x0f)); // definition header
  buf.u8(0); // reserved
  buf.u8(0); // little-endian architecture
  buf.u16(globalMesgNum);
  buf.u8(fields.length);
  for (const [fNum, size, baseType] of fields) {
    buf.u8(fNum);
    buf.u8(size);
    buf.u8(baseType);
  }
}

function mapTurnTypeToCoursePoint(t) {
  switch (t) {
    case "L": return 6;  // left
    case "R": return 7;  // right
    case "S": return 8;  // straight
    case "SL": return 19; // slight_left
    case "SR": return 21; // slight_right
    case "U": return 23; // u_turn
    default: return 0;   // generic
  }
}

/**
 * Encode a cycling/walking route into a binary Garmin FIT Course file (.fit).
 */
export function encodeFitCourse({
  name = "RideNav",
  pts = [],
  turns = [],
  mode = "bike",
  totalDistM = null,
  totalTimeS = null,
}) {
  if (pts.length < 2) {
    throw new Error("At least 2 points are required to encode a FIT course");
  }

  const nowFit = Math.max(1, Math.floor(Date.now() / 1000) - FIT_EPOCH_UNIX);
  // Cumulative distances along pts
  const cumDist = [0];
  for (let i = 1; i < pts.length; i++) {
    cumDist.push(cumDist[i - 1] + haversineM(pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1]));
  }
  const distTotal = Math.max(1, totalDistM || cumDist[cumDist.length - 1]);
  const speedMps = mode === "walk" ? 1.4 : 5.5;
  const durTotal = Math.max(pts.length, Math.round(totalTimeS || distTotal / speedMps));

  const body = new ByteBuf();

  // 0: file_id (global 0)
  writeDef(body, 0, 0, [
    [0, 1, T_ENUM],    // type = 6 (course)
    [1, 2, T_UINT16],  // manufacturer = 1 (garmin)
    [2, 2, T_UINT16],  // product
    [3, 4, T_UINT32Z], // serial_number
    [4, 4, T_UINT32],  // time_created
  ]);
  body.u8(0);
  body.u8(6);
  body.u16(1);
  body.u16(0);
  body.u32(100265);
  body.u32(nowFit);

  // 1: course (global 31)
  writeDef(body, 1, 31, [
    [4, 1, T_ENUM],     // sport (2=cycling, 11=walking)
    [5, 24, T_STRING],  // name
  ]);
  body.u8(1);
  body.u8(mode === "walk" ? 11 : 2);
  body.bytes(encodeUtf8Fixed(name, 24));

  // 2: lap (global 19)
  const first = pts[0];
  const last = pts[pts.length - 1];
  writeDef(body, 2, 19, [
    [253, 4, T_UINT32], // timestamp
    [2, 4, T_UINT32],   // start_time
    [3, 4, T_SINT32],   // start_position_lat
    [4, 4, T_SINT32],   // start_position_long
    [5, 4, T_SINT32],   // end_position_lat
    [6, 4, T_SINT32],   // end_position_long
    [7, 4, T_UINT32],   // total_elapsed_time (ms)
    [8, 4, T_UINT32],   // total_timer_time (ms)
    [9, 4, T_UINT32],   // total_distance (cm)
  ]);
  body.u8(2);
  body.u32(nowFit + durTotal);
  body.u32(nowFit);
  body.i32(degToSemicircles(first[0]));
  body.i32(degToSemicircles(first[1]));
  body.i32(degToSemicircles(last[0]));
  body.i32(degToSemicircles(last[1]));
  body.u32(Math.round(durTotal * 1000));
  body.u32(Math.round(durTotal * 1000));
  body.u32(Math.round(distTotal * 100));

  // 3: event (global 21) -> timer start
  writeDef(body, 3, 21, [
    [253, 4, T_UINT32], // timestamp
    [0, 1, T_ENUM],     // event (0=timer)
    [1, 1, T_ENUM],     // event_type (0=start, 4=stop_all)
    [4, 1, T_ENUM],     // event_group
  ]);
  body.u8(3);
  body.u32(nowFit);
  body.u8(0);
  body.u8(0);
  body.u8(0);

  // 4: record (global 20)
  writeDef(body, 4, 20, [
    [253, 4, T_UINT32], // timestamp
    [0, 4, T_SINT32],   // position_lat
    [1, 4, T_SINT32],   // position_long
    [5, 4, T_UINT32],   // distance (cm)
  ]);
  const scaleRatio = distTotal / Math.max(1, cumDist[cumDist.length - 1]);
  for (let i = 0; i < pts.length; i++) {
    const dM = cumDist[i] * scaleRatio;
    const tSec = nowFit + Math.round((dM / distTotal) * durTotal);
    body.u8(4);
    body.u32(tSec);
    body.i32(degToSemicircles(pts[i][0]));
    body.i32(degToSemicircles(pts[i][1]));
    body.u32(Math.round(dM * 100));
  }

  // 5: course_point (global 32) for turn-by-turn cues
  if (turns && turns.length > 0) {
    writeDef(body, 5, 32, [
      [1, 4, T_UINT32],   // timestamp
      [2, 4, T_SINT32],   // position_lat
      [3, 4, T_SINT32],   // position_long
      [4, 4, T_UINT32],   // distance (cm)
      [5, 1, T_ENUM],     // type
      [6, 16, T_STRING],  // name
    ]);
    for (const turn of turns) {
      const idx = Math.max(0, Math.min(pts.length - 1, turn.i ?? 0));
      const dM = cumDist[idx] * scaleRatio;
      const tSec = nowFit + Math.round((dM / distTotal) * durTotal);
      body.u8(5);
      body.u32(tSec);
      body.i32(degToSemicircles(pts[idx][0]));
      body.i32(degToSemicircles(pts[idx][1]));
      body.u32(Math.round(dM * 100));
      body.u8(mapTurnTypeToCoursePoint(turn.type));
      body.bytes(encodeUtf8Fixed(turn.road || turn.text || "转向", 16));
    }
  }

  // event timer stop_all
  body.u8(3);
  body.u32(nowFit + durTotal);
  body.u8(0);
  body.u8(4);
  body.u8(0);

  const dataBytes = body.toUint8Array();

  // 14-byte FIT header + data + 2-byte file CRC
  const totalLen = 14 + dataBytes.length + 2;
  const fit = new Uint8Array(totalLen);
  const dv = new DataView(fit.buffer);
  fit[0] = 14;         // header size
  fit[1] = 0x20;       // protocol version 2.0
  dv.setUint16(2, 2132, true); // profile version 21.32
  dv.setUint32(4, dataBytes.length, true);
  fit[8] = 0x2e;       // '.'
  fit[9] = 0x46;       // 'F'
  fit[10] = 0x49;      // 'I'
  fit[11] = 0x54;      // 'T'
  dv.setUint16(12, fitCrc16(fit, 0, 12), true);
  fit.set(dataBytes, 14);
  dv.setUint16(14 + dataBytes.length, fitCrc16(fit, 0, 14 + dataBytes.length), true);
  return fit;
}
