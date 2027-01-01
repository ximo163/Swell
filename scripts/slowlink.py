"""测试用的慢线路：把连接原样转到另一个端口，每个方向都晚一会儿才送到。只加延迟，不限速度。

用法：slowlink.py <监听端口> <目标端口> <单程延迟，秒>
"""
import queue
import socket
import socketserver
import sys
import threading
import time

LISTEN, TARGET, DELAY = int(sys.argv[1]), int(sys.argv[2]), float(sys.argv[3])


def carry(source, sink):
    waiting = queue.Queue()

    def deliver():
        while True:
            due, data = waiting.get()
            time.sleep(max(0, due - time.monotonic()))
            try:
                if data:
                    sink.sendall(data)
                else:
                    sink.shutdown(socket.SHUT_WR)
                    return
            except OSError:
                return

    thread = threading.Thread(target=deliver, daemon=True)
    thread.start()
    while True:
        try:
            data = source.recv(65536)
        except OSError:
            data = b""
        waiting.put((time.monotonic() + DELAY, data))
        if not data:
            break
    thread.join()


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        with socket.create_connection(("127.0.0.1", TARGET)) as target:
            for end in (self.request, target):
                end.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            back = threading.Thread(target=carry, args=(target, self.request), daemon=True)
            back.start()
            carry(self.request, target)
            back.join()


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


Server(("127.0.0.1", LISTEN), Handler).serve_forever()
