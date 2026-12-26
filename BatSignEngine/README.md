# BatSign Engine

The signing engine inside [BatSign](../README.md): the Mach-O tools and the
CMS sealer that rewrites a bundle's code signature on-device, embeds the
provisioning profile and entitlements, and produces an install-ready app.

The engine is consumed as a Swift package with two targets:

- `BatSignEngine` — the C++ core (Mach-O parsing, bundle rewriting, CMS
  signing through OpenSSL).
- `BatSignEngineKit` — the Swift facade the app talks to. Every call the app
  makes goes through it.

## License

The engine derives from open-source signing work; its licenses ship in
[LICENSE](LICENSE) and [LICENSE_LC](LICENSE_LC) and remain part of this
distribution.
