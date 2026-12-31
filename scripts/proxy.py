"""测试用代理：同一个端口同时认 SOCKS5 和 HTTP CONNECT，都要求用户名 proxy、密码 "p@ss word"。"""
import base64
import socket
import socketserver
import sys
import threading

USER, PASSWORD = b"proxy", b"p@ss word"


def pump(a, b):
    try:
        while data := a.recv(65536):
            b.sendall(data)
    except OSError:
        pass
    try:
        b.shutdown(socket.SHUT_WR)
    except OSError:
        pass


class Handler(socketserver.StreamRequestHandler):
    rbufsize = 0

    def handle(self):
        first = self.rfile.read(1)
        target = self.socks() if first == b"\x05" else self.http(first)
        if target is None:
            return
        with target:
            threading.Thread(target=pump, args=(self.connection, target), daemon=True).start()
            pump(target, self.connection)

    def socks(self):
        methods = self.rfile.read(self.rfile.read(1)[0])
        if 2 not in methods:
            self.wfile.write(b"\x05\xff")
            return None
        self.wfile.write(b"\x05\x02")
        self.rfile.read(1)
        user = self.rfile.read(self.rfile.read(1)[0])
        password = self.rfile.read(self.rfile.read(1)[0])
        ok = (user, password) == (USER, PASSWORD)
        self.wfile.write(b"\x01\x00" if ok else b"\x01\x01")
        if not ok:
            return None
        assert self.rfile.read(4) == b"\x05\x01\x00\x03"
        host = self.rfile.read(self.rfile.read(1)[0]).decode()
        port = int.from_bytes(self.rfile.read(2), "big")
        target = socket.create_connection((host, port))
        self.wfile.write(b"\x05\x00\x00\x01\x00\x00\x00\x00\x00\x00")
        return target

    def http(self, first):
        head = first
        while not head.endswith(b"\r\n\r\n"):
            byte = self.rfile.read(1)
            if not byte:
                return None
            head += byte
        lines = head.decode().split("\r\n")
        token = base64.b64encode(USER + b":" + PASSWORD).decode()
        if f"Proxy-Authorization: Basic {token}" not in lines:
            self.wfile.write(b"HTTP/1.1 407 Proxy Authentication Required\r\n\r\n")
            return None
        host, port = lines[0].split()[1].rsplit(":", 1)
        target = socket.create_connection((host, int(port)))
        self.wfile.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
        return target


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
