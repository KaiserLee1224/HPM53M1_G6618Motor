#!/usr/bin/env python3
"""Offline CAN PID v1 frame encoder/ACK decoder. Never opens a CAN device."""
import argparse
import math
import struct

FIELDS = ("ikp", "iki", "ikd", "vkp", "vki", "vkd", "pkp", "pki", "pkd")
KEYS = {name: ((i // 3 + 1) << 4) | (i % 3) for i, name in enumerate(FIELDS)}
STATUS = ("OK", "BAD_COMMAND", "BAD_KEY", "BAD_FORMAT", "INVALID", "RANGE", "LOCKED",
          "BUSY", "UNSUPPORTED", "BAD_TID", "INCOMPLETE", "EXPIRED", "APPLY_ERROR",
          "FLASH", "VERIFY", "CONFLICT", "BAD_VERSION")


def frames(tid, action, args):
    """Yield one request at a time; the caller must wait for each positive ACK."""
    def packet(op, field=0, raw=0):
        return struct.pack("<BBBBI", op, tid, field, 1, raw)

    if action in ("read", "base"):
        for name in args or FIELDS:
            yield packet(1 if action == "read" else 8, KEYS[name])
    elif action == "set":
        values = {}
        for entry in args:
            name, value = entry.split("=", 1)
            if name in values or name not in KEYS:
                raise ValueError("unknown or repeated field: " + name)
            number = float(value)
            if not math.isfinite(number) or number < 0 or (number == 0 and name.endswith("kp")):
                raise ValueError("invalid gain: " + entry)
            values[name] = struct.unpack("<I", struct.pack("<f", number))[0]
        if not values:
            raise ValueError("set requires name=value")
        mask = sum(1 << FIELDS.index(name) for name in values)
        yield packet(2, raw=mask)
        for name, bits in values.items():
            yield packet(3, KEYS[name], bits)
        yield packet(4, raw=mask)
        for name in values:
            yield packet(1, KEYS[name])
    else:
        if args:
            raise ValueError("unexpected argument")
        op, raw = {"cancel": (5, 0), "save": (7, 0x45564153), "factory": (13, 0x54434146),
                   "status": (11, 0), "caps": (12, 0)}[action]
        yield packet(op, raw=raw)


def decode(data):
    if len(data) != 8 or not data[0] & 0x80:
        raise ValueError("expected eight ACK data bytes")
    op, tid, key, status, word = struct.unpack("<BBBBI", data)
    label = STATUS[status] if status < len(STATUS) else "UNKNOWN"
    info = f"OP=0x{op:02X} TID={tid} KEY=0x{key:02X} {label}"
    if not status and op in (0x81, 0x83, 0x86, 0x88):
        return info + f" value={struct.unpack_from('<f', data, 4)[0]:.9g}"
    if not status and op in (0x87, 0x8B, 0x8D):
        return info + (f" active=0x{word & 511:03X} saved=0x{(word>>9) & 511:03X}"
                       f" dirty={(word>>18)&1} restore_error={(word>>19)&1} editing={(word>>20)&1}")
    return info + f" data=0x{word:08X}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--node", type=lambda n: int(n, 0), default=1)
    parser.add_argument("--tid", type=lambda n: int(n, 0), default=1)
    parser.add_argument("action", choices=("read", "base", "set", "cancel", "save",
                                           "factory", "status", "caps", "decode"))
    parser.add_argument("args", nargs="*", help="fields: " + ", ".join(FIELDS))
    opt = parser.parse_args()
    if not 0 <= opt.node <= 15 or not 1 <= opt.tid <= 255:
        parser.error("node: 0..15; tid: 1..255")
    try:
        if opt.action == "decode":
            print(decode(bytes.fromhex(" ".join(opt.args))))
            return
        packets = list(frames(opt.tid, opt.action, opt.args))
        for data in packets:
            print(f"{0x1A0 | opt.node:03X}  {data.hex(' ').upper()}  ->  {0x1B0 | opt.node:03X}")
    except (ValueError, KeyError, OverflowError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
