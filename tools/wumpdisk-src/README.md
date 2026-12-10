# wumpdisk-src - vendored wump sources (provenance)

Copies of the C900 software campaign's Coherent wump port
(telperion2025/Commodore_900_software, ports/bsdgames-pool/wump/coherent/):
wump.c (the K&R Coherent port), pathnames.h (Coherent paths) and
wump.info (the instructions file). Vendored HERE because the CI runner
cannot cross-checkout the sibling repo; when the port changes upstream,
refresh these copies together (the wumpdisk factory compiles exactly
what is vendored here).
