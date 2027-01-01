# References: WhatsApp media upload + forwarding dedup (2027-01-01)

Keeper links for the teardown on how WhatsApp forwards media without
re-uploading it, and the content-addressed media store behind it.

## Official WhatsApp sources (confirmed)

- WhatsApp Help, forwarding limits and labels (confirms forwarding does not
  re-upload, the "Forwarded" and "Forwarded many times" labels, the 5-chat
  limit): https://faq.whatsapp.com/1053543185312573
- WhatsApp Help, how to send/forward media:
  https://faq.whatsapp.com/453914586839706
- WhatsApp blog, "More changes to forwarding" (April 2020, 1-chat limit on
  highly forwarded messages, reported ~70% reduction in their spread):
  https://blog.whatsapp.com/more-changes-to-forwarding
- WhatsApp Encryption Overview, Technical white paper (media is E2E encrypted,
  random per-file key, key delivered inside the encrypted message, encrypted
  blob stored on the server): https://www.whatsapp.com/security

## Protocol and crypto detail (open clients, confirm the wire format)

- whatscore media package (Go), exact scheme: 32-byte mediaKey, HKDF-SHA256 with
  "WhatsApp Image/Video/Audio/Document Keys" info strings, 112-byte expansion
  (16B IV + 32B AES-256 key + 32B MAC key), AES-256-CBC + PKCS#7, HMAC-SHA256
  truncated to 10 bytes, fileSha256:
  https://pkg.go.dev/github.com/angga0x3/whatscore/protocol/media
- robertdavidgraham/whats-dec, WhatsApp end-to-end media decryptor (download URL
  field, media key field, decryption path):
  https://github.com/robertdavidgraham/whats-dec
- "How to decrypt WhatsApp end-to-end media files," Security Boulevard (walks the
  key expansion and AES-CBC + HMAC scheme):
  https://securityboulevard.com/2020/01/how-to-decrypt-whatsapp-end-to-end-media-files/

## Secondary / inference (server-side model, not official)

- KodeKloud system design note, "How WhatsApp Shares Media" (separate ciphertext
  blob store, blob reuse on forward, retention window; used only as corroboration
  for the clearly-labeled inference in the report):
  https://notes.kodekloud.com/docs/DevOps-Interview-Questions-and-Answers-Scenario-Based-Prep/System-Design/How-WhatsApp-Shares-Media/page

## Key takeaways

- Every NEW upload rolls a random 32-byte mediaKey, so the server only ever sees
  ciphertext it cannot read. This is what makes cross-user dedup of identical
  content impossible.
- A forward reuses the original envelope (same url, mediaKey, fileEncSha256), so
  the bytes are uploaded once and referenced many times. Dedup works down a
  forward chain, not across independent uploads.
- Server model (inference): content-addressed blob store keyed by fileEncSha256,
  sharded by the hash, fronted by a CDN, with TTL expiry and on-demand re-upload
  from the sender's device.
