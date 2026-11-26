// A Vercel Board (@vercel/board) on this Mac, for one person: a shared notebook that you and
// your coding agents both write in, where the board records who really wrote each line.
// README.md beside this file says how to set it up.
//
//   start it:   node ~/.dotfiles/board/server.mjs
//
// The shape of the whole file:
//
//   a request arrives ─▶ Node's web server ─▶ adapter ─▶ team.fetch ─▶ a response goes back
//
// Nothing that is yours is kept in this folder, which is a public repo: the secrets and the
// data are in your home folder (part 1).

import { createServer } from 'node:http'
import { mkdirSync, readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { getRequestListener } from '@hono/node-server' // turns Node's (req, res) into Request → Response
import { board, HttpError } from '@vercel/board'
import { local } from '@vercel/board/backend-local' // "keep the log in a file on this machine"

// ---- 1. Where things are -------------------------------------------------------------------
//   API_PORT        the port, on this Mac only
//   BOARD_CALLERS   the callers' secrets: one line per caller, name=secret (./make-callers)
//   BOARD_DIR       the folder the log is kept in: one SQLite file, local.db
const PORT = Number(process.env.API_PORT ?? 4200)
const URL_OF_BOARD = `http://127.0.0.1:${PORT}/api/board`
const CALLERS = process.env.BOARD_CALLERS ?? `${homedir()}/.config/vb/callers.env`
const DATA = process.env.BOARD_DIR ?? `${homedir()}/.local/share/vb`

// ---- 2. Who may call it --------------------------------------------------------------------
// A caller proves who it is by sending its secret. We build a lookup from secret to name.
const callers = new Map()
let lines
try {
  lines = readFileSync(CALLERS, 'utf8').split('\n')
} catch {
  throw new Error(`no callers file at ${CALLERS}: run ./make-callers first`)
}
for (const line of lines) {
  if (!line.includes('=')) continue
  const [name, secret] = line.split('=').map((part) => part.trim())
  if (secret.length < 32) throw new Error(`the secret for ${name} is too short`)
  callers.set(secret, name.toLowerCase())
}
if (callers.size === 0) throw new Error(`${CALLERS} is empty: run ./make-callers first`)

// Board runs this once for every request. The id is what it records on everything that
// caller writes, and what a task's owner is.
function authenticate(request) {
  if (request.credential === null) return null // no secret: nobody
  const name = callers.get(request.credential)
  if (!name) throw new HttpError(401, 'unauthorized', 'this board does not know that secret')
  return { id: `local:user:${name}`, kind: 'person', handle: name }
}

// ---- 3. What the board does by itself ------------------------------------------------------
// A watcher is a `vb tail` the board runs for us, with a function attached.
const watch = {
  // One line in this terminal for every event in `work`.
  see: {
    tail: 'work',
    run: async ({ event }) => {
      const who = event.actor?.handle ?? '?'
      console.log(`saw  ${event.cursor}  ${event.type}  #${event.message?.id ?? '-'}  by ${who}`)
    },
  },
  // When a task in `work` is held for a person, say so in the channel `inbox`.
  hold: {
    tail: 'work',
    run: async ({ event, board }) => {
      if (event.type !== 'task.blocked') return
      const { kind, reason } = event.payload
      await board.post('inbox', `#${event.message.id} is waiting for a person (${kind}): ${reason}`)
    },
  },
}

// ---- 4. The board itself -------------------------------------------------------------------
mkdirSync(DATA, { recursive: true })
const team = board({
  backend: local({ dir: DATA }),
  url: URL_OF_BOARD,
  basePath: '/api/board',
  authenticate,
  watch,
})

// ---- 5. Who may do what, from the first second ---------------------------------------------
// A new board lets every caller do everything. So at each start: a caller below with no grant
// yet gets one, and the three wide-open defaults are removed. A grant changed later with
// `vb grants` is left alone.
const STARTING_GRANTS = {
  jacob: { '*': 'all' }, // you: everything, including changing these rules
  agent: { '*': [], work: ['read', 'post', 'label'] }, // a session doing one task
  foreman: { '*': [], work: ['read', 'post', 'label'] }, // the session you talk to
}
const WIDE_OPEN = new Set(['all-users', 'all-projects', 'all-apps'])

async function setStartingGrants() {
  const before = await team.grants()
  const named = new Set(before.flatMap((g) => g.principals.map((p) => p.userId)).filter(Boolean))
  const names = new Set(callers.values())
  for (const [name, can] of Object.entries(STARTING_GRANTS)) {
    if (!names.has(name) || named.has(name)) continue
    await team.createGrant({ principals: [{ kind: 'user', userId: name }], can })
    console.log(`grants: gave ${name} its starting grant`)
  }
  for (const grant of before) {
    if (!grant.principals.some((p) => WIDE_OPEN.has(p.kind))) continue
    await team.revokeGrant(grant.id, { lockMeOut: true }) // the board's own code is never locked out
    console.log(`grants: removed the wide-open default ${grant.id}`)
  }
}

// ---- 6. A web server in front of it --------------------------------------------------------
// 127.0.0.1 means "this Mac only". Nothing else on the network can reach the board.
await setStartingGrants()
createServer(getRequestListener(team.fetch)).listen(PORT, '127.0.0.1', () => {
  console.log(`board at ${URL_OF_BOARD}, log in ${DATA}`)
  console.log(`callers: ${[...callers.values()].join(', ')}`)
})
