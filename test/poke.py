#!/usr/bin/env python3
"""Runs commands in a debug build's serial root shell (THINOS_DEBUG=1): boots IMAGE in QEMU, waits until it's up,
runs each command (lines on stdin), prints the output, saves screen.png, stops the VM.
    test/poke.py IMAGE < commands"""
import os, socket, subprocess, sys, time, shutil
img = os.path.abspath(sys.argv[1]); d = os.path.dirname(img)
shutil.copy('/usr/share/OVMF/OVMF_VARS_4M.fd', f'{d}/vars.fd')
subprocess.run(['cp', '--sparse=always', img, f'{d}/test.img'], check=True)
for f in ('serial.sock', 'mon.sock'):
    try: os.remove(f'{d}/{f}')
    except FileNotFoundError: pass
q = subprocess.Popen(['qemu-system-x86_64', '-machine', 'q35,accel=kvm', '-cpu', 'host', '-m', '1024', '-smp', '2',
    '-drive', 'if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd', '-drive', f'if=pflash,format=raw,file={d}/vars.fd',
    '-drive', f'file={d}/test.img,format=raw,if=virtio,cache=unsafe', '-nic', 'user,model=virtio-net-pci', '-device', 'virtio-rng-pci',
    '-vga', os.environ.get('VGA', 'std'), '-display', 'none',
    '-serial', f'unix:{d}/serial.sock,server,nowait', '-monitor', f'unix:{d}/mon.sock,server,nowait'])
for _ in range(40):  # QEMU makes its sockets as it starts: slower on a busy machine
    if os.path.exists(f'{d}/serial.sock'): break
    time.sleep(0.5)
s = socket.socket(socket.AF_UNIX); s.connect(f'{d}/serial.sock'); s.settimeout(1)
buf = b''
def read(until, limit):
    global buf
    end = time.time() + limit
    while time.time() < end and until not in buf:
        try: buf += s.recv(65536)
        except socket.timeout: pass
    return until in buf
ok = read(b'thinOS is up', 180)
print('up' if ok else 'NOT UP', flush=True)
time.sleep(int(os.environ.get('SETTLE', '5')))
for cmd in sys.stdin.read().splitlines():
    if not cmd.strip(): continue
    buf = b''
    s.send(cmd.encode() + b"; echo __DO''NE__\n")
    read(b'__DONE__\r\n', 60)
    out = buf.decode(errors='replace').replace('\r', '')
    body = out.split('\n', 1)[1] if '\n' in out else ''      # the first line is the shell echoing the command
    print(f'$ {cmd}\n' + body.split('__DONE__', 1)[0][-4000:], flush=True)
m = socket.socket(socket.AF_UNIX); m.connect(f'{d}/mon.sock'); time.sleep(0.3)
m.send(f'screendump {d}/screen.ppm\n'.encode()); time.sleep(1.5); m.send(b'quit\n'); time.sleep(0.5)
q.wait(timeout=30)
subprocess.run(['convert', f'{d}/screen.ppm', f'{d}/screen.png'])
for f in ('test.img', 'vars.fd', 'screen.ppm'): os.remove(f'{d}/{f}')
