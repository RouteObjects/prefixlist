#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the real three-process AS-LAB pipeline against a loopback IRRd peer, not a Junos device."""

import argparse
import hashlib
import ipaddress
import os
import subprocess
import sys
import unittest
from contextlib import ExitStack
from pathlib import Path
from types import ModuleType


# The offline IRRd peer is a test helper, not a package/runtime dependency. Only load
# the reviewed helper from asroutes commit 8817dae; never run arbitrary checkout code.
HELPER_SHA256 = "3fab75b7ac8747c7e43586d9c18b586fe4856ab7a17d9b4a619c06111db9a19c"


def load_helper(path):
    source = path.read_bytes()
    if hashlib.sha256(source).hexdigest() != HELPER_SHA256:
        raise ValueError("unexpected AS-LAB helper; use scripts/test-as-lab-pipeline.py from asroutes 8817dae")
    module = ModuleType("as_lab_peer")
    module.__file__ = str(path)
    exec(compile(source, str(path), "exec"), module.__dict__)
    return module


def executable(path):
    binary = Path(path).resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise argparse.ArgumentTypeError(f"not an executable file: {path}")
    return binary


class JunosExactPipeline(unittest.TestCase):
    def render(self, family, query, key):
        peer = self.helper.PipelineTests()
        self.addCleanup(peer.doCleanups)
        peer.setUp()
        members, origins = self.helper.fixture_data(self.fixture / "LABA.rpsl")
        queries = [(query + asn, self.helper.frame(" ".join(origins[key, asn])))
                   for asn in ("AS64496", "AS64497")]

        with ExitStack() as stack:
            def start(argv, stdin):
                child = stack.enter_context(subprocess.Popen(
                    argv, stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE))
                stack.callback(child.kill)
                return child

            resolver = start([self.resolver, "as-set", *peer.endpoint, "AS-LAB"], subprocess.DEVNULL)
            routes = start([self.routes, family, "--stdin", *peer.endpoint], resolver.stdout)
            resolver.stdout.close()
            renderer = start([self.renderer, "--vendor", "junos", "--name", "CUSTOMERS"], routes.stdout)
            routes.stdout.close()

            peer.serve("irrresolve", [("!iAS-LAB,1", members)])
            peer.serve("asroutes", queries)
            rendered, errors = renderer.communicate(timeout=self.helper.TIMEOUT)
            self.assertEqual((renderer.returncode, errors), (0, b""))
            for upstream in (resolver, routes):
                self.assertEqual((upstream.wait(timeout=self.helper.TIMEOUT), upstream.stderr.read()), (0, b""))
            peer.no_more_connections()
            return rendered

    def check_announcements(self, rendered, expected, unlisted):
        lead = "set policy-options prefix-list CUSTOMERS "
        self.assertEqual(rendered, "".join(lead + prefix + "\n" for prefix in expected).encode("ascii"))
        # Interpret the emitted commands independently of Swift and compare complete
        # route prefixes (address AND length), not address containment or coverage.
        entries = set()
        for command in rendered.decode("ascii").splitlines():
            *tokens, prefix = command.split()
            self.assertEqual(tokens, lead.split())
            entries.add(ipaddress.ip_network(prefix, strict=True))
        for announcement in expected:
            self.assertIn(ipaddress.ip_network(announcement), entries)
        for announcement in unlisted:
            self.assertNotIn(ipaddress.ip_network(announcement), entries)

    def test_ipv4_registered_siblings_only(self):
        self.check_announcements(self.render("-4", "!g", "route"),
                                 ["192.0.2.0/25", "192.0.2.128/25"],
                                 ["192.0.2.0/24", "192.0.2.0/26"])

    def test_ipv6_registered_siblings_only(self):
        self.check_announcements(self.render("-6", "!6", "route6"),
                                 ["2001:db8::/48", "2001:db8:1::/48"],
                                 ["2001:db8::/47", "2001:db8::/49"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("irrresolve", type=executable, help="built irrresolve as-set executable")
    parser.add_argument("asroutes", type=executable, help="built asroutes with --stdin")
    parser.add_argument("prefixlist", type=executable, help="built prefixlist executable")
    parser.add_argument("--asroutes-checkout", type=Path, required=True,
                        help="asroutes checkout containing the pinned AS-LAB helper")
    parser.add_argument("--fixture", type=Path,
                        help="optional AS-LAB directory; defaults to the asroutes SwiftPM dependency checkout")
    args = parser.parse_args()
    try:
        helper = load_helper(args.asroutes_checkout.resolve() / "scripts/test-as-lab-pipeline.py")
        fixture = (args.fixture or helper.DEFAULT_FIXTURE).resolve(strict=True)
        if not (fixture / "LABA.rpsl").is_file():
            raise ValueError("AS-LAB fixture does not contain LABA.rpsl")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    JunosExactPipeline.helper, JunosExactPipeline.fixture = helper, fixture
    JunosExactPipeline.resolver, JunosExactPipeline.routes = args.irrresolve, args.asroutes
    JunosExactPipeline.renderer = args.prefixlist
    unittest.main(argv=[sys.argv[0]], verbosity=2)
