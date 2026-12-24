# Day 103: How do you log out 90 million people at once, when every server checks tickets by itself?

**Date:** 2026-12-24
**Difficulty:** Advanced (builds on caching Day 19, authorization Day 35, load shedding Day 13, WebSocket gateways Day 98)
**Topic:** Sessions, tokens, logout and key rotation. How to prove who someone is on every request, and how to take that proof back.
**Stack relevance:** Supabase Auth hands out exactly the kind of token this lesson is about, and your RLS rules trust it. Section 6 covers the gap.
**Lab:** real signed tokens, a real Redis and a real Postgres. Script: [labs/103-logout-lab.sh](labs/103-logout-lab.sh).

**How to read the claims:**
- **LAB** = I ran it today, twice in its final form. Numbers are from the first run unless I give a range.
- **SOURCE** = stated in search excerpts of the linked page. I could not open the full pages, because this environment blocks those sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Six words you need

- **Authentication:** who are you? (Day 35 covered the other question: what may you do?)
- **Session:** a row on the server saying "this browser is Pooja". The browser holds only the row's random ID. *A coat check number: useless without the cloakroom.*
- **JWT (signed token):** a small note that says "this is Pooja, valid until 15:00", signed so nobody can alter it. *A stamped festival wristband: any guard can check it without phoning anyone.*
- **Access token:** the wristband. Short life, shown on every request.
- **Refresh token:** a longer-lived secret, shown only to the auth server to get a new wristband.
- **JWKS:** a public web address listing the keys that verify signatures. *A poster showing guards what a real stamp looks like.*

The whole lesson is one tension: **a wristband is fast because nobody phones the office. That is also why the office cannot cancel it.**

---

## 1. The company and the breaking number

**Facebook, 28 September 2018. About 90 million people had to log in again.** (SOURCE)

- Three bugs combined in the "View As" feature, and it exposed access tokens in the page's HTML (SOURCE).
- A stolen token works without a password. That is why Facebook said nobody needed to change theirs (SOURCE).
- Facebook reset tokens for 50 million accounts it believed were affected, plus 40 million more as a precaution (SOURCE). Two weeks later it revised the number actually stolen to about 30 million (SOURCE).

**Two problems hide in that number:**

1. **Taking the tickets back.** If each server checks tickets alone, how does it learn that 90 million are now bad?
2. **The crowd at the door.** Password checks are slow on purpose, to frustrate attackers. One hash took **267 ms** of a CPU core in my lab. If all 90 million came back within an hour:
   - 90,000,000 / 3,600 = **25,000 logins per second**
   - 25,000 x 0.267 s = about **6,700 CPU cores doing nothing but passwords** (INFERENCE from my lab's hash settings. Facebook's real figures are not public)
   - Spread over 24 hours, it is about 280 cores.

**The opposite failure: Microsoft, 15 March 2021.**
- An automated job removed a signing key that was marked "retain". The automation ignored the mark (SOURCE).
- Apps began rejecting good tokens signed with that key (SOURCE).
- The key list was rolled back at 21:05 UTC, but the stated impact ran from about 19:00 to 09:25 the next day, roughly **14 hours** (SOURCE).

Facebook needed to cancel trust quickly. Microsoft cancelled trust by accident. A good design makes the first easy and the second hard.

---

## 2. Why the naive designs die

There are two demo designs. Each fails in the opposite way.

### Naive design A: a session row in one database, read on every request

*Every guard phones the head office for every guest.*

1. **Every request needs the office.** At 100,000 requests per second, you make 100,000 lookups per second before doing any real work.
2. **Distance.** A lookup beside the server took 0.035 ms (LAB). From Mumbai to a database in Virginia it is roughly 200 ms (MEMORY).
3. **One office down, every door shut.** Even pages that need no fresh data stop working.

What it does well: logout is instant. The lab accepted **0** requests afterwards.

### Naive design B: a signed token, checked locally, and nothing else

*Wristbands only. No phones.*

One core verified **11,477 tokens per second** with no network (LAB). Then it breaks:

1. **Logout does nothing on the server.** I gave a token a 5 second life and logged out after 1 second. The server accepted **387 more requests** over the next 4 seconds. With a one hour token, that gap is up to one hour.
2. **Replacing the signing key rejects honest users.** Fifty servers cached the key list for 3 seconds. I swapped the key in one step. **2,845 of 17,850** brand-new, valid tokens were rejected, because servers did not know the new stamp yet. So were **1,441** slightly older tokens, because other servers had already forgotten the old stamp.
3. **Two tabs look like a thief.** Suppose each refresh token works once, and reuse is treated as theft. In a simulation, two tabs refreshed at the same moment for 1,000 honest users. **All 1,000 were logged out.**

---

## 3. The architecture, top to bottom

```
Clients (browser, phone, embed)
  |  Job: hold a short access token and a refresh token.
  |  Refresh early, at a random moment, from one tab only.
  |  Analogy: renew your wristband before it expires, not all at midnight.
  v
Edge / CDN
  |  Job: serve public content with no login at all. Cache the public key list.
  |  Rate limit the login page.
  |  Analogy: the open lobby, with the stamp poster on the wall.
  v
Load balancer
  |  Job: send the request to any healthy server. No sticky sessions needed.
  |  Analogy: any ticket window will do.
  v
Stateless app tier
  |  Job: check signature, expiry, issuer, audience. Then check a small local denylist.
  |  Analogy: a guard who reads the wristband, then glances at the "banned" list.
  |
  |-- ordinary request ------> do the work
  |-- sensitive request -----> also ask the session store
  |                            Analogy: phone the office only for the vault.
  v
Session cache (Redis) <---- pushes "session X ended" to every app server
  |  Job: fast session lookups, and fast bad news.
  |  Analogy: a radio channel to all guards.
  v
Session database (primary + replicas, sharded by user ID)
  |  Job: the truth. One row per session, with the refresh token's hash.
  |  Refresh reads the PRIMARY, because a lagging replica may miss a logout.
  |  Analogy: the office ledger.
  v
Auth service, isolated from the rest
  |  Job: passwords, issuing tokens, holding the private signing key.
  |  Has its own CPU pool and an admission queue.
  |  Analogy: the one room that owns the stamp.
  v
Async queue
     Job: audit log, "new device" email, closing open WebSockets, cleanup.
     Analogy: paperwork done after the guest has walked in.
```

**A real version: Netflix.** It moved token checks to the edge. The edge opens the device's token and passes services an internal, integrity-protected identity object called a **Passport**. The original tokens do not travel past the edge (SOURCE). Hundreds of services then need to understand one format, not every kind of token.

**One request, end to end.** Pooja opens a project at 14:00 with a token valid until 14:15.
1. The app server verifies the signature in about 0.09 ms, and finds no denylist match.
2. At 14:05 she clicks "log out everywhere" on her phone. The session rows are deleted.
3. A message goes to all app servers. Her laptop's next request is refused, though its token looks valid until 14:15.
4. If one server missed the message, that server is wrong for at most 10 minutes. The expiry is the safety net.

**What breaks at three sizes (INFERENCE):**

| Active users | What works | What breaks next |
|---|---|---|
| 1,000 | A session row in Postgres, read every time | Nothing. Honestly, stop here if you can |
| 100,000 | Same, with Redis in front | Users far from the database feel the lookup |
| 10 million+ | Local token checks, pushed denylist, sharded sessions | Mass logout, key rotation, and the login crowd |

---

## 4. The transferable mechanisms

**1. Split the fast proof from the revocable proof.**
- The access token is quick to check and hard to cancel, so keep it short. The refresh token is slow to check and easy to cancel, so it can live longer.
- Token life is a dial. With 1 million active users (INFERENCE, simple division):

| Access token life | Worst logout gap | Refresh calls per second |
|---|---|---|
| 1 hour | 1 hour | 278 |
| 5 minutes | 5 minutes | 3,333 |
| 1 minute | 1 minute | 16,667 |

**2. Push the exceptions, not the state.**
- Almost every token is good. So do not ask "is this one good?" each time. Broadcast the few bad ones.
- With the pushed denylist, the lab accepted **1** request after logout, within about 1 ms, on a single machine.
- An entry can be forgotten once its token would have expired, so the list stays small. One million entries took **129 MB** in Redis (LAB).
- **The catch:** when I cut the push channel, the logged-out token was accepted. Push is for speed. Expiry is for certainty. You need both. A server that reconnects must reload the full list first.

**3. Revoke at the right size.**
- *One session:* deny its session ID.
- *One user:* store "refuse this user's tokens issued before 14:05". One small entry covers every device.
- *Everyone:* store one global "issued before" time, or revoke the signing key.
- Listing 90 million sessions one by one would need about 11.6 GB on every server (INFERENCE from 129 bytes each).

**4. Overlap trust when you rotate a key.**
- Order: **publish** the new key, **wait** for caches, **sign** with it, **wait** for old tokens to expire, then **remove** the old one.
- Same 50 servers, done this way: **0 rejected** in both groups (LAB).
- This is the expand, migrate, contract pattern from schema changes (Day 58). Never change the writer and all the readers in one step.
- Each token names its key with a `kid` (key ID), so a server knows which one to use.

**5. Single use, with a short grace window.**
- Refresh token **rotation** means each one works once. If an old one shows up again, someone may have copied it, so the whole session ends.
- But honest clients repeat themselves: two tabs, or a phone that lost signal before the reply arrived. A 10 second grace window brought wrongful logouts from 1,000 to **0** (simulation).
- Supabase uses 10 seconds by default and advises against changing it (SOURCE). Auth0 has the same idea, called leeway, and it is off by default (SOURCE).
- This is idempotency (Day 12) again: a retry is not a new request.

**6. Protect slow work with admission control.**
- Password hashing is meant to be expensive, so it is easy to overload. Give it separate machines, a fixed number of slots, and a queue that says "try again in 20 seconds".
- People who already hold valid tokens must never wait behind that queue.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of request

| Request | If the session store is down | Why |
|---|---|---|
| View a public scene | Serve it (availability) | No identity is needed |
| Open your own project | Trust the token until expiry (availability) | Small harm, short window |
| Change password, export, billing | Refuse (consistency) | A stolen token here causes lasting damage |
| Refresh a token | Refuse, and let the client retry (consistency) | This is the only place where logout is truly enforced |

**This design's choice:** accept a small, known staleness for ordinary reads. Pay for a fresh check on dangerous actions. Write the staleness down as a number: "logout takes effect within 5 minutes everywhere, and at once for billing."

### Cost against latency

- Checking sessions every time costs a network trip per request, and logout is instant.
- Checking tokens locally costs only CPU, and logout is late.
- **Microsoft picked a third point.** Its Continuous Access Evaluation issues tokens lasting up to **28 hours**, and pushes critical events such as a disabled account to the services. It aims for near real time, with up to **15 minutes** possible (SOURCE). Long tokens mean the system keeps working when the auth service is down. Push keeps them safe.

### The systems-thinking lens: the login storm

```
many users lose their tokens at once
   -> everyone hits the login service
   -> each login burns ~270 ms of CPU, so a queue builds
   -> requests time out, but the server still finishes hashing for them
   -> users and apps retry, adding more hashes
   -> even less finished work, more timeouts, more retries
```

This is a **metastable failure**: the trigger is gone, but the retries keep the system down (Day 13). Adding servers helps slowly, since new machines are instantly buried too.

**What breaks the loop:**
- **Reset in waves.** Revoke the highest-risk accounts now and the precautionary ones over the following hours. Facebook's 50 and 40 million split is a natural line. I have no evidence that they staggered it.
- **Drop work nobody is waiting for.** Check the deadline before hashing, not after.
- **Back off with jitter.** Clients wait longer each time, by a random amount.
- **Cool down key lookups.** An unknown `kid` tempts a server to refetch the key list. In a simulation, 10,000 junk tokens caused 10,000 fetches. With a 30 second cooldown, they caused **1**. Otherwise an attacker can use your servers to flood your own auth service.

**The senior question:** not "sessions or JWTs?" but **"how long can a stolen or logged-out token still work, and who agreed to that number?"**

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**What already helps you:**
- **Published scenes on R2 need no login.** If the auth system fails, embeds on customers' sites keep rendering. Keep the runtime and its shared WebGL context completely free of login code.
- **Supabase already splits the two tokens**, rotates refresh tokens and handles the 10 second grace window.
- **Asymmetric signing keys are available.** A Cloudflare Worker can verify a user with the public key alone. It never needs a secret that could also create tokens.

**Your next ceiling: RLS believes the token, not the session.**
- Supabase says signing out revokes the refresh token, but the access token stays valid until it expires (SOURCE).
- So if you remove a contractor from a workspace:
  - A policy that looks up a **membership table** blocks them on the next query. Good.
  - A policy that reads a role or workspace **from inside the token** keeps letting them in until expiry.
- **Rule:** the token says who. The database says what they may do.

**Closing the gap for sensitive tables.** Each Supabase access token carries a `session_id` that matches a row in `auth.sessions` (SOURCE). A policy can check that the row still exists. How you write it matters. I tested the idea on plain Postgres with my own tables, 200,000 rows owned by one user (LAB, range over both runs):

| Policy | Time |
|---|---|
| Owner check only | 10 to 16 ms |
| Plus session check, run for **every row** | **658 to 688 ms** |
| Plus session check, wrapped in `(select ...)` | 10 to 12 ms |

The wrapper lets Postgres run the check once per query. Supabase recommends it for functions whose answer does not depend on the row (SOURCE). After I deleted the session row, the same user saw **0** rows.

```sql
create function private.session_alive() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from auth.sessions
    where id = ((select auth.jwt()) ->> 'session_id')::uuid
  )
$$;

create policy "session must still exist" on billing_details
as restrictive for all to authenticated
using ((select private.session_alive()));
```

I ran this exact SQL on plain Postgres 16 with a stand-in `auth` schema: 2 rows visible while the session lived, 0 after it ended. I have not run it on a Supabase project, so test it on a branch first. Create the `private` schema before you start. `restrictive` means it must pass in addition to your normal policies.

**What I would do, in order:**
1. **Measure your gap.** Sign in, copy the access token, sign out, then call the API with the copy. Write down how long it still works.
2. **Search your policies for roles read from the token.** Move them to a membership table lookup.
3. **Add the session check** to billing, API keys, member management and deletion. Leave ordinary reads alone.
4. **Practise one key rotation.** Supabase's docs say to wait at least 20 minutes after creating a standby key. For revoking the old key, one page also says 20 minutes, while another example says token life plus 15 minutes (SOURCE). Use the longer wait: 1 hour 15 minutes for 1 hour tokens. In a real key leak, revoke at once and accept the disruption.
5. **Close open WebSockets on logout.** A connection checked only at connect time can outlive the token (Day 98).

**What not to do yet:** build a Redis denylist. At your size, short tokens plus a session check on sensitive tables cover the need with no new service to run.

---

## 7. Check yourself

<details><summary>1. A teammate says: "We delete the token from the browser on logout, so logout works." What is missing?</summary>

That removes one copy. Anyone who already copied the token can keep using it until it expires. A real logout ends the session on the server, and the expiry or a denylist limits what is left.
</details>

<details><summary>2. Your signing key leaks. Do you follow publish, wait, sign, wait, remove?</summary>

No. That order is for planned rotation. With a leaked key, an attacker can create a token for any user, so every minute of overlap helps them. Publish a new key and remove the old one immediately. Some honest requests will fail and need a refresh. If you kept a standby key published beforehand, servers already know the new stamp, and the disruption is much smaller.
</details>

<details><summary>3. Why should a refresh read the primary database, and not a replica?</summary>

A replica can lag. If someone logs out and a refresh reads an old copy, the auth server issues a new token for a session that has ended. That turns a tiny lag into a full extra token lifetime, and it can repeat.
</details>

---

## 8. References, explained in plain language

**Facebook, "Security Update" (28 Sept 2018) and "An Update on the Security Issue" (12 Oct 2018).** The first explains the "View As" flaw and the 90 million resets. The second corrects the stolen count to about 30 million, and says attackers moved outward from about 400,000 accounts through friends lists. *Read them for:* acting on a wide estimate first, and refining it later.

**Auth0, "Facebook access token data breach: early look".** An identity company's outside view of the same event. I saw it in the results but did not get its text, so I cannot summarise its argument. *Read it for:* a second opinion.

**Microsoft's preliminary root cause report (LN01-P8Z) and coverage by Windows Central and Redmond.** The key was marked to be kept, automation ignored the mark, and apps trusted the published list. *Read it for:* why a published key list is production configuration, and deserves a staged rollout like code.

**Microsoft Learn, "Continuous access evaluation".** Explains long tokens combined with pushed events. Both the app and the API must support it, otherwise tokens keep the usual 1 hour default. *Read it for:* a real middle path between sessions and pure tokens.

**Netflix, "Edge Authentication and Token-Agnostic Identity Propagation".** How Netflix moved token handling to the edge and gave services one internal identity object. *Read it for:* what to do when many services each parse tokens their own way.

**InfoQ video, "User & Device Identity for Microservices @ Netflix Scale", Satyajit Thadeshwar.** The conference talk on the same design. *Watch it if* you prefer a speaker and slides over a long article.

**Okta developer blog, "Why JWTs Suck as Session Tokens", Randall Degges, with slides.** A deliberately loud argument that most ordinary websites are better off with plain sessions. *Read it for:* the strongest case against using tokens by default. For a small, single-region app, I think it is right.

**RFC 9700, "Best Current Practice for OAuth 2.0 Security" (January 2025).** The internet standards body's security advice. For browser and mobile apps, refresh tokens must either be tied to the client or be rotated. It accepts that revoking on reuse also forces the honest user to log in again. *Read it for:* the official reasoning behind mechanism 5.

**Auth0 docs, "Configure Refresh Token Rotation".** Shows reuse detection and the leeway setting. Reuse of an old token cancels the whole token family. *Read it for:* clear examples of who gets which token when.

**OWASP cheat sheets and testing guide.** Free security checklists. The password sheet says a hash should generally take under one second. The testing guide says logout must end the session on the server, not only in the browser. *Read them for:* a checklist to run against your own app.

**AWS Builder Center, "JWT revocation: why logout can leave an access token working", and WorkOS, "The stateless JWT logout problem".** Two practical articles on today's gap. AWS suggests a session version number, so one increment cancels every token for that session. *Read them for:* more ways to build mechanism 3.

**Supabase docs: signing out, sessions, signing keys, JWT claims, and RLS performance.** These define your real behaviour: what sign-out does, the 10 second reuse window, the standby and rotate steps, the edge caching keys for 10 minutes, and the `(select ...)` wrapper. *Read the signing keys page* before you touch a key.

**I looked for Reddit and Stack Overflow threads too.** The search returned none that matched, so I list none.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Around 3:00 they agree to assume the user is already logged in, and put authentication out of scope. That is a fair way to save time. If an interviewer asks you to put it back, a strong answer is: "Short signed tokens checked on each API server, refresh tokens stored in a database, and a session check for contest submissions. Before a contest I would refresh tokens early and at random times, so 100,000 people do not all hit the login service at the starting minute."

---

## 9. One-line takeaway

A signed token is fast because nobody asks the office, so decide in advance how long it may be wrong, and keep a faster way to spread bad news.

---

## Sources

- Facebook, Security Update: https://about.fb.com/news/2018/09/security-update/
- Facebook, October update: https://about.fb.com/news/2018/10/update-on-security-issue/
- Auth0 on the Facebook breach: https://auth0.com/blog/facebook-access-token-data-breach-early-look/
- Microsoft preliminary report, LN01-P8Z (PDF copy): https://s3.documentcloud.org/documents/20515443/authentication-errors-across-multiple-microsoft-services-tracking-id-ln01-p8z.pdf
- Windows Central on the outage: https://www.windowscentral.com/microsoft-explains-why-teams-xbox-live-and-office-365-went-down-week
- Redmond Magazine on the outage: https://redmondmag.com/articles/2021/03/16/azure-ad-outage.aspx
- Microsoft, continuous access evaluation: https://learn.microsoft.com/entra/identity/conditional-access/concept-continuous-access-evaluation
- Netflix edge authentication (syndicated copy): https://noise.getoto.net/2021/02/09/edge-authentication-and-token-agnostic-identity-propagation/
- InfoQ talk, Netflix identity: https://www.infoq.com/presentations/netflix-user-identity
- Okta, Why JWTs Suck as Session Tokens: https://developer.okta.com/blog/2017/08/17/why-jwts-suck-as-session-tokens
- Slides, Randall Degges: https://speakerdeck.com/rdegges/jwts-suck
- RFC 9700: https://www.rfc-editor.org/info/rfc9700
- Auth0, refresh token rotation: https://auth0.com/docs/secure/tokens/refresh-tokens/configure-refresh-token-rotation
- OWASP, password storage: https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html
- OWASP, testing logout: https://owasp.org/www-project-web-security-testing-guide/latest/4-Web_Application_Security_Testing/06-Session_Management_Testing/06-Testing_for_Logout_Functionality
- AWS Builder Center, JWT revocation: https://builder.aws.com/content/3LoZLNXj3qq2fzeQ9FVlEMYnL0H/jwt-revocation-why-logout-can-leave-an-access-token-working
- WorkOS, stateless JWT logout: https://workos.com/blog/stateless-jwt-logout-problem
- Supabase, signing out: https://supabase.com/docs/guides/auth/signout
- Supabase, sessions: https://supabase.com/docs/guides/auth/sessions
- Supabase, signing keys: https://supabase.com/docs/guides/auth/signing-keys
- Supabase, JWTs: https://supabase.com/docs/guides/auth/jwts
- Supabase, JWT claims: https://supabase.com/docs/guides/auth/jwt-fields
- Supabase, RLS performance: https://supabase.com/docs/guides/troubleshooting/rls-performance-and-best-practices-Z5Jjwv
