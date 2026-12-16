// Dictators signaling server (Cloudflare Worker + Durable Object).
// It only passes WebRTC connection offers between the players of a room; the
// game itself then runs directly between their computers. Same protocol as
// libs/gdcore/net/signaling_server.gd:
//   client -> server  { type: "host" }               -> { type: "hosted", room, id: 1 }
//                     { type: "join", room }         -> { type: "joined", room, id }  (others get { type: "peer", id })
//                     { type: "signal", to, data }   -> peer `to` gets { type: "signal", from, data }
//   server -> client  { type: "left", id }  { type: "closed" }  { type: "error", code }
// Routing: wss://<worker>/host opens a new room, wss://<worker>/join/<ROOM> joins one.

const ROOM_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const MAX_PEERS = 16;

function newRoom() {
  const bytes = crypto.getRandomValues(new Uint8Array(6));
  return Array.from(bytes, (b) => ROOM_CHARS[b % ROOM_CHARS.length]).join("");
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Dictators signaling server\n", { status: 200 });
    }
    let room = "";
    let role = "";
    const parts = url.pathname.split("/").filter((p) => p.length > 0);
    if (parts[0] === "host") {
      room = newRoom();
      role = "host";
    } else if (parts[0] === "join" && parts[1]) {
      room = parts[1].toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 12);
      role = "join";
    } else {
      return new Response("Use /host or /join/<ROOM>", { status: 404 });
    }
    const stub = env.ROOMS.get(env.ROOMS.idFromName(room));
    const headers = new Headers(request.headers);
    headers.set("X-Room", room);
    headers.set("X-Role", role);
    return stub.fetch(new Request(request.url, { headers }));
  },
};

export class Room {
  constructor(state, env) {
    this.state = state;
  }

  async fetch(request) {
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.state.acceptWebSocket(server);
    server.serializeAttachment({
      room: request.headers.get("X-Room"),
      role: request.headers.get("X-Role"),
      id: 0,
    });
    return new Response(null, { status: 101, webSocket: client });
  }

  peers() {
    const out = new Map();
    for (const ws of this.state.getWebSockets()) {
      const a = ws.deserializeAttachment();
      if (a && a.id > 0) out.set(a.id, ws);
    }
    return out;
  }

  send(ws, msg) {
    try {
      ws.send(JSON.stringify(msg));
    } catch (e) {
      // The socket is closing.
    }
  }

  async webSocketMessage(ws, data) {
    let msg;
    try {
      msg = JSON.parse(typeof data === "string" ? data : new TextDecoder().decode(data));
    } catch (e) {
      return;
    }
    const me = ws.deserializeAttachment();
    const peers = this.peers();
    switch (msg.type) {
      case "host": {
        if (me.role !== "host" || me.id !== 0) return;
        if (peers.has(1)) {
          this.send(ws, { type: "error", code: "room_taken" });
          return;
        }
        me.id = 1;
        ws.serializeAttachment(me);
        await this.state.storage.put("next", 2);
        this.send(ws, { type: "hosted", room: me.room, id: 1 });
        break;
      }
      case "join": {
        if (me.id !== 0) return;
        if (!peers.has(1)) {
          this.send(ws, { type: "error", code: "no_room" });
          return;
        }
        if (peers.size >= MAX_PEERS) {
          this.send(ws, { type: "error", code: "room_full" });
          return;
        }
        const id = (await this.state.storage.get("next")) || 2;
        await this.state.storage.put("next", id + 1);
        for (const other of peers.values()) this.send(other, { type: "peer", id });
        me.id = id;
        ws.serializeAttachment(me);
        this.send(ws, { type: "joined", room: me.room, id });
        break;
      }
      case "signal": {
        if (me.id === 0) return;
        const to = peers.get(Number(msg.to));
        if (to) this.send(to, { type: "signal", from: me.id, data: msg.data || {} });
        break;
      }
    }
  }

  async webSocketClose(ws) {
    await this.drop(ws);
  }

  async webSocketError(ws) {
    await this.drop(ws);
  }

  async drop(ws) {
    const me = ws.deserializeAttachment();
    if (!me || me.id === 0) return;
    const peers = this.peers();
    peers.delete(me.id);
    for (const other of peers.values()) {
      this.send(other, me.id === 1 ? { type: "closed" } : { type: "left", id: me.id });
    }
    if (me.id === 1 || peers.size === 0) {
      for (const other of peers.values()) other.close(1000, "closed");
      await this.state.storage.deleteAll();
    }
  }
}
