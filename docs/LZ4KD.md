# LZ4KD compressor experiment

This branch adds Huawei's LZ4KD 4 KiB compressor as a built-in Linux crypto
algorithm and allows `memcomp` to select it with:

```text
memcomp.compressor=lz4kd
```

The production default remains `zstd`. The new `CONFIG_CRYPTO_LZ4KD=y`
implementation is linked into `vmlinux`, exports no new symbols, and is covered
by the memcomp KUnit suite:

- `memcomp_test_lz4kd_crypto_roundtrip`
- `memcomp_test_lz4kd_delta_roundtrip`

The delta codec is present for the follow-up SDDC layer. This experiment alone
does not yet add Crystal Hybridswap's cross-page alias/delta manager to
`memcomp`; `lz4kd` is the stateless per-page compressor.
