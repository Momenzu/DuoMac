# Security

DuoMac can see and control a whole Mac. No independent expert has reviewed its security yet. Reviews are very welcome.

## How it works

- The Mac helper listens on TCP port 47820.
- Connections use TLS 1.2 with a pre-shared key (TLS_PSK_WITH_AES_128_GCM_SHA256). The key comes from a random 256-bit secret in the pairing code.
- This cipher has no forward secrecy. If the secret leaks, traffic someone recorded earlier could be decrypted.
- The secret is kept in the Keychain on both devices. Unpairing in the helper replaces it.
- One iPhone or iPad can be connected at a time. Every device paired with the same code can connect.

## Staying safe

- Treat the pairing code like a password. Don't post a picture of it.
- Don't open port 47820 on your router. To connect from elsewhere, use a private network such as Tailscale.
- Quit the helper when you don't need it.

## Reporting a problem

Please use GitHub's private vulnerability reporting on this repository, under the Security tab, instead of a public issue.
