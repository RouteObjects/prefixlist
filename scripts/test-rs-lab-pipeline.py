#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Exercise irrresolve route-set | prefixlist against RS-LAB, without a router or public IRR."""

import argparse
import json
import re
import socket
import subprocess
import sys
import unittest
from contextlib import ExitStack
from ipaddress import ip_network
from pathlib import Path

TIMEOUT = 8


def frame(text):
    payload = (text + "\n").encode("ascii")
    return f"A{len(payload)}\n".encode("ascii") + payload + b"C\n"


def fixture_reply(snapshot):
    # Only the frozen LABA root/child/leaf graph, not a general RPSL parser.
    # Preserve duplicates and mixed families; never send the expected CLI output.
    sets = {}
    for block in snapshot.read_text(encoding="ascii").strip().split("\n\n"):
        fields = dict(line.split(":", 1) for line in block.splitlines())
        if "route-set" in fields and fields["source"].strip() == "LABA":
            sets[fields["route-set"].strip()] = [
                item.strip() for key in ("members", "mp-members") for item in fields[key].split(",")
            ]

    def expand(name):
        for item in sets[name]:
            if item.startswith("RS-"):
                yield from expand(item)
            else:
                yield item

    return frame(" ".join(expand("RS-LAB")))


class RouteSetPipeline(unittest.TestCase):
    def render(self, family, vendor):
        with socket.socket() as listener, ExitStack() as stack:
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)
            listener.settimeout(TIMEOUT)

            def start(args, stdin):
                child = stack.enter_context(subprocess.Popen(
                    args, stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE))
                stack.callback(child.kill)
                return child

            # CHANGE: The OS pipe carries the resolver's actual bytes. No translation
            # of bare exact CIDRs into caret expressions is permitted here.
            resolver = start([self.resolver, "route-set", f"-{family}", "--host", "127.0.0.1",
                              "--port", str(listener.getsockname()[1]), "--sources", "LABA", "RS-LAB"],
                             subprocess.DEVNULL)
            renderer = start([self.renderer, "--rpsl-range", "--vendor", vendor, "--name", "CUSTOMERS"],
                             resolver.stdout)
            resolver.stdout.close()
            connection, _ = listener.accept()
            with connection, connection.makefile("rb") as stream:
                connection.settimeout(TIMEOUT)
                for command, reply in [
                    ("!!", None), ("!n irrresolve", b"C\n"), ("!s-lc", frame("ALT,LABA")),
                    ("!sLABA", b"C\n"), ("!iRS-LAB,1", self.reply), ("!q", None),
                ]:
                    self.assertEqual(stream.readline(512), (command + "\n").encode("ascii"))
                    if reply is not None:
                        connection.sendall(reply)
                self.assertEqual(stream.read(1), b"")

            output, errors = renderer.communicate(timeout=TIMEOUT)
            self.assertEqual((resolver.wait(timeout=TIMEOUT), resolver.stderr.read()), (0, b""))
            self.assertEqual((renderer.returncode, errors), (0, b""))
            self.assertTrue(output.endswith(b"\n"))
            return output.decode("ascii").splitlines()

    def decode(self, line, family, vendor):
        if vendor == "junos":
            pattern = (r"set policy-options route-filter-list CUSTOMERS (\S+) "
                       r"(?:exact|prefix-length-range /([0-9]+)-/([0-9]+))")
        else:
            keyword = "ip" if family == 4 else "ipv6"
            pattern = keyword + r" prefix-list CUSTOMERS permit (\S+)(?: ge ([0-9]+))?(?: le ([0-9]+))?"
        match = re.fullmatch(pattern, line)
        self.assertIsNotNone(match, line)
        prefix, lower, upper = match.groups()
        base = ip_network(prefix)
        self.assertEqual(base.version, family)
        low = int(lower) if lower else base.prefixlen
        high = int(upper) if upper else (base.max_prefixlen if lower else base.prefixlen)
        self.assertTrue(base.prefixlen <= low <= high <= base.max_prefixlen, line)
        if vendor == "ios-xe" and lower:
            self.assertGreater(low, base.prefixlen)
        return base, low, high

    def check_family(self, family):
        oracle = json.loads((self.fixture / "expected" / f"ipv{family}.json").read_bytes())
        for vendor in ("junos", "ios-xe"):
            with self.subTest(family=family, vendor=vendor):
                rules = [self.decode(line, family, vendor) for line in self.render(family, vendor)]
                if vendor == "junos":
                    self.assertEqual(len({base for base, _, _ in rules}), len(rules))
                for field, expected, count in [("matches", True, 12), ("nonMatches", False, 14)]:
                    self.assertEqual(len(oracle[field]), count)
                    for text in oracle[field]:
                        route = ip_network(text)
                        candidates = [rule for rule in rules if route.subnet_of(rule[0])]
                        # CHANGE: Junos selects the longest base before testing its bounds.
                        # IOS XE accepts any matching permit entry in this generated list.
                        if vendor == "junos" and candidates:
                            candidates = [max(candidates, key=lambda rule: rule[0].prefixlen)]
                        matched = any(low <= route.prefixlen <= high for _, low, high in candidates)
                        self.assertEqual(matched, expected, f"{vendor}: {text}")

    def test_ipv4(self):
        self.check_family(4)

    def test_ipv6(self):
        self.check_family(6)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("irrresolve", type=Path)
    parser.add_argument("prefixlist", type=Path)
    parser.add_argument("--fixture", type=Path, required=True, help="RS-LAB directory from irrresolve")
    args = parser.parse_args()
    RouteSetPipeline.resolver = args.irrresolve.resolve(strict=True)
    RouteSetPipeline.renderer = args.prefixlist.resolve(strict=True)
    RouteSetPipeline.fixture = args.fixture
    RouteSetPipeline.reply = fixture_reply(args.fixture / "LABA.rpsl")
    unittest.main(argv=[sys.argv[0]], verbosity=2)
