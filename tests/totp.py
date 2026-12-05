"""Drive the real QR ceremony and SSH client using disposable accounts."""

import base64
from contextlib import contextmanager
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


bastion, peer, workdir = sys.argv[1:4]


def code(seed, offset=0):
    step = int(time.time() // 30) + offset
    digest = hmac.digest(base64.b32decode(seed), struct.pack(">Q", step), hashlib.sha1)
    start = digest[-1] & 15
    number = int.from_bytes(digest[start:start + 4], "big") & 0x7fffffff
    return f"{number % 1_000_000:06d}"


@contextmanager
def docker_terminal(container, *command):
    master, slave = pty.openpty()
    try:
        with os.fdopen(slave, "r+b", buffering=0) as terminal:
            proc = subprocess.Popen(["docker", "exec", "-it", container, *command],
                                    stdin=terminal, stdout=terminal, stderr=terminal)
        try:
            yield master, proc
        finally:
            proc.kill()
            proc.wait()
    finally:
        os.close(master)


def enroll(user):
    transcript = b""
    seed = None
    answered = 0
    with docker_terminal(bastion, "bastion-enroll", user) as (master, proc):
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


def check_account_lock(alice):
    # Hold Alice's lock from a separate process, exactly as phone recovery does.
    # The ready line makes contention deterministic without relying on SSH timing.
    command = ["docker", "exec", "-i", bastion, "flock", "/var/lib/bastion/totp/.lock-alice",
               "sh", "-c", "echo locked; cat >/dev/null"]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as holder:
        try:
            assert select.select([holder.stdout], [], [], 5)[0]
            assert holder.stdout.readline() == b"locked\n"
            jump("alice", code(alice), False)
        finally:
            holder.stdin.close()
            holder.wait(timeout=5)
    login = "experimental" if os.environ.get("BASTION_EXPERIMENTAL_KEYS") == "yes" else "alice"
    jump(login, code(alice), True)


def verify_at_prompt(alice, bob):
    probe = ["docker", "exec", bastion, "flock", "-n", "/var/lib/bastion/totp/.lock-alice", "true"]
    with docker_terminal(peer, "ssh", "-J", "alice", "destination", "true") as (master, proc):
        prompt = b""
        while b"verification code:" not in prompt.lower():
            assert select.select([master], [], [], 8)[0], "no verification prompt"
            chunk = os.read(master, 4096)
            assert chunk, "SSH exited before asking for the code"
            prompt += chunk
        assert subprocess.run(probe, timeout=5).returncode == 1
        jump("bob", code(bob), True)
        token = code(alice)
        os.write(master, token.encode() + b"\n")
        assert proc.wait(timeout=8) == 0
    subprocess.run(probe, check=True, timeout=5)
    return token


state = Path(workdir, "test-seeds")
if "--after-recreate" in sys.argv:
    alice, used = state.read_bytes().splitlines()
    jump("alice", used.decode(), False)
    # Wait for a new code and a fresh attempt window.
    time.sleep(31)
    check_account_lock(alice)
    subprocess.run(["docker", "exec", bastion, "bastion-enroll", "--remove", "alice"],
                   check=True, timeout=5)
    jump("alice", code(alice, 1), False)
    replacement = enroll("alice")
    jump("alice", code(replacement), True)
else:
    alice = enroll("alice")
    bob = enroll("bob")
    repeat = subprocess.run(["docker", "exec", "-t", bastion, "bastion-enroll", "alice"],
                            capture_output=True, timeout=5)
    assert repeat.returncode != 0 and b"already enrolled" in repeat.stdout
    other_code = code(bob)
    if other_code in {code(alice, i) for i in (-1, 0, 1)}:
        other_code = code(bob, 1)
    jump("alice", other_code, False)
    used = verify_at_prompt(alice, bob)
    # Pair each mismatched identity with a valid code for the requested account.
    jump("mismatch", code(alice, 1), False)
    jump("wrong-key", code(bob, 1), False)
    state.write_bytes(alice + b"\n" + used.encode())
