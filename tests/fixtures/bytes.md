# Full-range byte fixture

`bytes.bin` is the canonical 267-byte fixture for the Muse raw-byte contract.
It is binary data and must not be decoded or normalized as text.

## Exact recipe

- Offsets `0x0000` through `0x00FF` contain every byte from `0x00` through
  `0xFF` in ascending order. At each of these offsets, the byte equals the
  low byte of the offset.
- Offsets `0x0100` through `0x010A` contain the bytes
  `00 00 C0 AF ED A0 80 F5 FF 00 00`.

The tail includes repeated zero bytes and byte sequences that are invalid as
UTF-8. Consumers must preserve all values and the exact length.

## Verified identity

The SHA-256 digest of the 267-byte file is
`c553c4786769b40f14efdd9b72e5d563b3f75f00cbb77932760077652740de4d`.
