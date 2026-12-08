#!/usr/bin/env python3
"""Write the ktcp seed sessions (record format: see ktcp_fuzz.c) into the directory given as argv[1].

Layouts are the x86-64 host layouts of the elks/include/linuxmt/tcpdev.h structs as ktcp_fuzz
builds them (8-byte `struct socket *`), and ELKS's AF_INET (0). Frames carry valid IP/TCP checksums.
"""
import struct, sys, os

MAC_ME = bytes.fromhex("525400123456")
MAC_PEER = bytes.fromhex("525400abcdef")
IP_ME = bytes([10, 0, 2, 15])
IP_PEER = bytes([10, 0, 2, 2])

def csum(b):
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack("!%dH" % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xffff) + (s >> 16)
    return (~s) & 0xffff

def rec(kind, body):
    return struct.pack("<BH", kind, len(body)) + body

def eth(payload, etype=0x0800):
    return rec(0, MAC_ME + MAC_PEER + struct.pack("!H", etype) + payload)

def ip(proto, payload):
    h = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), 1, 0, 64, proto, 0, IP_PEER, IP_ME)
    h = h[:10] + struct.pack("!H", csum(h)) + h[12:]
    return h + payload

def tcp(sport, dport, seq, ack, flags, data=b""):
    h = struct.pack("!HHIIBBHHH", sport, dport, seq, ack, 5 << 4, flags, 4096, 0, 0)
    pseudo = IP_PEER + IP_ME + struct.pack("!BBH", 0, 6, len(h) + len(data))
    c = csum(pseudo + h + data)
    return ip(6, h[:16] + struct.pack("!H", c) + h[18:] + data)

def sockaddr(port, addr=b"\0\0\0\0"):
    return struct.pack("<H", 0) + struct.pack("!H", port) + addr + b"\0" * 8

SOCK, NEWSOCK = 0x1000, 0x2000
def tdc(cmd, sock, rest):
    return rec(1, struct.pack("<B7xQ", cmd, sock) + rest)

FIN, SYN, RST, PSH, ACK = 1, 2, 4, 8, 16

def server_session():
    s = tdc(1, SOCK, struct.pack("<iii", 0, 0, 0) + sockaddr(80))           # TDC_BIND :80
    s += tdc(4, SOCK, struct.pack("<i", 5))                                  # TDC_LISTEN
    s += tdc(2, SOCK, struct.pack("<Qi", NEWSOCK, 0))                        # TDC_ACCEPT
    s += eth(tcp(1234, 80, 1000, 0, SYN))
    s += eth(tcp(1234, 80, 1001, 1, ACK))
    s += eth(tcp(1234, 80, 1001, 1, PSH | ACK, b"GET / HTTP/1.0\r\n\r\n"))
    s += tdc(8, NEWSOCK, struct.pack("<ii", 512, 1))                         # TDC_READ
    s += tdc(9, NEWSOCK, struct.pack("<ii", 5, 1) + b"hello")                # TDC_WRITE
    return s
# Not in the seeds on purpose: an RST here (or the peer's SYN|ACK in client_session) makes ktcp free
# its only queued retransmit, and rmv_from_retrans() (tcp_output.c) then writes through NULL
# (n = next; n->prev = NULL). Every seed would crash on that one bug, so the seeds stop short of it.

def client_session():
    s = tdc(1, SOCK, struct.pack("<iii", 0, 0, 0) + sockaddr(0))
    s += tdc(3, SOCK, sockaddr(23, IP_PEER))                                 # TDC_CONNECT
    s += eth(struct.pack("!HHBBH6s4s6s4s", 1, 0x0800, 6, 4, 2, MAC_PEER, IP_PEER, MAC_ME, IP_ME), 0x0806)
    s += tdc(8, SOCK, struct.pack("<ii", 100, 1))                            # TDC_READ
    return s

def ping_session():
    icmp = struct.pack("!BBHHH", 8, 0, 0, 7, 1) + b"abcdefgh"
    icmp = icmp[:2] + struct.pack("!H", csum(icmp)) + icmp[4:]
    arp_req = struct.pack("!HHBBH6s4s6s4s", 1, 0x0800, 6, 4, 1, MAC_PEER, IP_PEER, b"\0" * 6, IP_ME)
    udp = struct.pack("!HHHH", 68, 67, 8 + 4, 0) + b"ping"
    return eth(arp_req, 0x0806) + eth(ip(1, icmp)) + eth(ip(17, udp))

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
for name, data in (("server.bin", server_session()), ("client.bin", client_session()), ("ping.bin", ping_session())):
    with open(os.path.join(out, name), "wb") as f:
        f.write(data)
