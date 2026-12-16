# Signaling server for direct play

Direct play (Multiplayer -> Host by link) connects the players' computers with
WebRTC. To find each other they exchange connection offers through a tiny
signaling server; after that the game runs directly between the computers, and
the server sees nothing of it.

## Over the Internet: Cloudflare Worker (free plan is enough)

```sh
cd tools/signaling
npx wrangler login
npx wrangler deploy
```

Wrangler prints the address, e.g. `https://dictators-signal.<account>.workers.dev`.
In the game put `wss://dictators-signal.<account>.workers.dev` into
Multiplayer -> Host by link -> Signaling server (it is remembered in the settings).
Joining players do not need to set anything: the server is in the link.

## Local development

```sh
make signaling          # ws://127.0.0.1:8787, the same protocol in GDScript
```

## Protocol

JSON text messages over a WebSocket (see `worker.js` and
`libs/gdcore/net/signaling_server.gd`): `host` opens a room and returns its code,
`join` enters one, `signal` passes an SDP offer/answer or an ICE candidate to
one peer. Rooms hold up to 16 players and close when the host leaves.

## NAT

STUN (Google's public servers) is enough for most home networks. Strict
corporate or mobile networks need a TURN relay: add it in the user settings
file (`user://settings.cfg`, section `network`, key `ice_servers`) as
`[{"urls": ["turn:turn.example.com:3478"], "username": "...", "credential": "..."}]`.
