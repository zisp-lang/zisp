;;;; Run alexandria's test suite from vendor/alexandria, with the rt in
;;;; vendor/rt. ASDF's test-op runs every test interpreted, then compiled,
;;;; and signals an error when any fails.

(require "asdf")
(push (truename "vendor/rt/") asdf:*central-registry*)
(push (truename "vendor/alexandria/") asdf:*central-registry*)
(asdf:test-system "alexandria")
