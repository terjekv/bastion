"""Drive the real QR ceremony and SSH client using disposable accounts."""

import base64
import errno
import hashlib
import hmac
import os
from pathlib import Path
import pty
import re
import select
import struct
import subprocess
import sys
import time


gateway, peer, workdir = sys.argv[1:4]


def code(seed, offset=0):
    step = int(time.time() // 30) + offset
    digest = hmac.digest(base64.b32decode(seed), struct.pack(">Q", step), hashlib.sha1)
    start = digest[-1] & 15
    number = int.from_bytes(digest[start:start + 4], "big") & 0x7fffffff
    return f"{number % 1_000_000:06d}"


def enroll(user):
    master, slave = pty.openpty()
    proc = subprocess.Popen(["docker", "exec", "-it", gateway, "bastion-enroll", user],
                            stdin=slave, stdout=slave, stderr=slave)
    os.close(slave)
    transcript = b""
    seed = None
    answered = 0
    try:
        while select.select([master], [], [], 10)[0]:
            try:
                chunk = os.read(master, 8192)
            except OSError as error:
                if error.errno != errno.EIO:
                    raise
                break
            if not chunk:
                break
            transcript += chunk
            if transcript.count(b"Enter code from app") > answered:
                # UTF8 QR output contains block characters. Never log the seed or QR.
                assert any(block.encode() in transcript for block in "▀▄█")
                seed = re.search(rb"secret key is: ([A-Z2-7]+)", transcript)[1]
                os.write(master, code(seed).encode() + b"\n")
                answered += 1
        assert proc.wait(timeout=5) == 0 and b"Code confirmed" in transcript
        assert seed is not None
        return seed
    finally:
        os.close(master)
        proc.kill()
        proc.wait()


def jump(user, token, expect_success):
    result = subprocess.run(
        ["docker", "exec", "-e", "SSH_ASKPASS=/tmp/askpass", "-e", "SSH_ASKPASS_REQUIRE=force",
         "-e", f"TEST_CODE={token}", peer, "ssh", "-J", user, "destination", "echo", "jumped"],
        capture_output=True, timeout=12,
    )
    if expect_success:
        assert result.returncode == 0 and result.stdout.strip() == b"jumped", result.stderr
    else:
        assert result.returncode != 0 and b"Permission denied" in result.stderr, result.stderr


state = Path(workdir, "test-seeds")
if "--after-recreate" in sys.argv:
    alice, used = state.read_bytes().splitlines()
    jump("alice", used.decode(), False)
    # Wait for a new code and a fresh attempt window.
    time.sleep(31)
    jump("alice", code(alice), True)
else:
    alice = enroll("alice")
    bob = enroll("bob")
    repeat = subprocess.run(["docker", "exec", "-t", gateway, "bastion-enroll", "alice"],
                            capture_output=True, timeout=5)
    assert repeat.returncode != 0 and b"already enrolled" in repeat.stdout
    other_code = code(bob)
    if other_code in {code(alice, i) for i in (-1, 0, 1)}:
        other_code = code(bob, 1)
    jump("alice", other_code, False)
    jump("bob", code(bob), True)
    used = code(alice)
    jump("alice", used, True)
    # Pair each mismatched identity with a valid code for the requested account.
    jump("mismatch", code(alice, 1), False)
    jump("wrong-key", code(bob, 1), False)
    state.write_bytes(alice + b"\n" + used.encode())
