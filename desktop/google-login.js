// 用 Google 帳號登入網站。Google 不讓內嵌瀏覽器（Electron）登入：改報 Firefox 也會在輸完帳號後被判定「瀏覽器不安全」
// （Chromium 的特徵藏不完），Chrome 開著遠端偵錯（--remote-debugging-port）也一樣會被擋。
// 做法：App 的登入視窗照常從網站開始 Google 登入（OAuth 的 state 記在 App 這邊的 session），轉到 Google 的那一下攔下來，
// 把 Google 的網址交給電腦上的 Chrome／Edge（App 專用的設定檔，不碰使用者平常的瀏覽器資料）。
// 開瀏覽器時把網站的網域導到 App 自己開的本機 HTTPS 伺服器（--host-resolver-rules，憑證只信任這次產生的那一張），
// Google 登入完轉回網站的回呼網址（帶 code 和 state）就會送到 App 手上，再交給 App 的登入視窗載入，由網站完成登入。
const { app } = require('electron')
const { spawn, execFile } = require('child_process')
const crypto = require('crypto')
const fs = require('fs')
const https = require('https')
const path = require('path')

const log = (m) => require('./watchdog').log(`google login: ${m}`)

/** 找電腦上的 Chrome，沒有就用 Edge（Windows 10／11 都有內建） */
function findBrowser() {
  const env = process.env
  const candidates = [
    [env.ProgramFiles, 'Google/Chrome/Application/chrome.exe'],
    [env['ProgramFiles(x86)'], 'Google/Chrome/Application/chrome.exe'],
    [env.LOCALAPPDATA, 'Google/Chrome/Application/chrome.exe'],
    [env['ProgramFiles(x86)'], 'Microsoft/Edge/Application/msedge.exe'],
    [env.ProgramFiles, 'Microsoft/Edge/Application/msedge.exe'],
  ]
  for (const [root, rel] of candidates) {
    if (!root) continue
    const p = path.join(root, rel)
    if (fs.existsSync(p)) return p
  }
  return null
}

// ---- 自簽憑證（ECDSA P-256，只給這次的本機伺服器用；瀏覽器用 SPKI 雜湊指定只信任它） ----
function der(tag, body) {
  const n = body.length
  let len
  if (n < 128) len = Buffer.from([n])
  else {
    const b = []
    for (let v = n; v; v >>= 8) b.unshift(v & 255)
    len = Buffer.from([0x80 | b.length, ...b])
  }
  return Buffer.concat([Buffer.from([tag]), len, body])
}
const seq = (...items) => der(0x30, Buffer.concat(items))
function oid(s) {
  const p = s.split('.').map(Number)
  const out = [40 * p[0] + p[1]]
  for (const n of p.slice(2)) {
    const b = [n & 127]
    for (let v = n >> 7; v; v >>= 7) b.unshift((v & 127) | 128)
    out.push(...b)
  }
  return der(0x06, Buffer.from(out))
}
const int = (buf) => der(0x02, buf[0] & 0x80 ? Buffer.concat([Buffer.from([0]), buf]) : buf)
const utcTime = (d) => der(0x17, Buffer.from(d.toISOString().replace(/[-:T]/g, '').slice(2, 14) + 'Z'))

function makeCert(host) {
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
  const spki = publicKey.export({ type: 'spki', format: 'der' })
  const sigAlg = seq(oid('1.2.840.10045.4.3.2')) // ecdsa-with-SHA256
  const name = seq(der(0x31, seq(oid('2.5.4.3'), der(0x0c, Buffer.from(host)))))
  const serial = crypto.randomBytes(8)
  serial[0] &= 0x7f
  const now = Date.now()
  const tbs = seq(
    der(0xa0, int(Buffer.from([2]))), // v3
    int(serial),
    sigAlg,
    name,
    seq(utcTime(new Date(now - 3600e3)), utcTime(new Date(now + 24 * 3600e3))),
    name,
    spki,
    der(0xa3, seq(seq(oid('2.5.29.17'), der(0x04, seq(der(0x82, Buffer.from(host))))))), // subjectAltName: DNS
  )
  const sig = crypto.sign('sha256', tbs, privateKey)
  const cert = seq(tbs, sigAlg, der(0x03, Buffer.concat([Buffer.from([0]), sig])))
  return {
    cert: `-----BEGIN CERTIFICATE-----\n${cert.toString('base64').replace(/.{64}/g, '$&\n')}\n-----END CERTIFICATE-----\n`,
    key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    spkiHash: crypto.createHash('sha256').update(spki).digest('base64'),
  }
}

const DONE_PAGE =
  '<!doctype html><meta charset="utf-8"><title>登入完成</title>' +
  '<body style="font:18px/1.7 sans-serif;text-align:center;padding:80px 20px;background:#111;color:#eee">' +
  'Google 登入完成，回到 AllinOnePlayer 繼續。<br>這個視窗會自動關閉。</body>'

let current = null

/** 請瀏覽器正常關閉（taskkill 不加 /F 是送關閉訊息，下次開不會跳「未正確關閉」） */
function closeBrowser(child) {
  if (!child || child.exitCode !== null) return
  execFile('taskkill', ['/PID', String(child.pid), '/T'], { windowsHide: true }, () => {})
  setTimeout(() => {
    if (child.exitCode === null) child.kill()
  }, 5000)
}

/** 結束正在進行的外部瀏覽器登入：關伺服器、關瀏覽器 */
function cancel() {
  const me = current
  if (!me) return
  current = null
  me.finish(false)
}

app.on('will-quit', cancel)

/**
 * 在外部瀏覽器開 Google 的登入網址（googleUrl 要是 App 這邊產生的，裡面的 state 才對得上），等 Google 轉回網站的回呼網址。
 * 回傳回呼網址（交給 App 的登入視窗載入）；false：使用者關掉瀏覽器或取消；'busy'：專用設定檔的瀏覽器視窗已經開著；
 * null：找不到瀏覽器或開不起來（呼叫端改用 App 內登入）
 */
async function login(googleUrl) {
  const exe = findBrowser()
  if (!exe) return null
  let callbackHost
  try {
    callbackHost = new URL(new URL(googleUrl).searchParams.get('redirect_uri')).hostname
  } catch {
    return null
  }
  cancel()
  const { cert, key, spkiHash } = makeCert(callbackHost)
  return new Promise((resolve) => {
    let child = null
    let done = false
    const me = {
      finish(result) {
        if (done) return
        done = true
        if (current === me) current = null
        server.close()
        server.closeAllConnections?.()
        closeBrowser(child)
        resolve(result)
      },
    }
    // 網站網域的請求都會送到這裡；Google 轉回來的就是回呼網址（帶 code 或 error）
    const server = https.createServer({ cert, key }, (req, res) => {
      const u = new URL(req.url, `https://${callbackHost}`)
      if (!u.searchParams.has('code') && !u.searchParams.has('error')) {
        res.writeHead(404).end()
        return
      }
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', Connection: 'close' }).end(DONE_PAGE)
      log('got callback')
      setTimeout(() => me.finish(u.href), 300)
    })
    server.on('error', (e) => {
      log(`server: ${e.message}`)
      me.finish(null)
    })
    server.listen(0, '127.0.0.1', () => {
      const port = server.address().port
      const dir = path.join(app.getPath('userData'), 'GoogleLogin')
      fs.mkdirSync(dir, { recursive: true })
      // 不能加 --remote-debugging-port 或自動化參數：Google 會判定不安全
      child = spawn(
        exe,
        [
          `--user-data-dir=${dir}`,
          `--host-resolver-rules=MAP ${callbackHost} 127.0.0.1:${port}`,
          `--ignore-certificate-errors-spki-list=${spkiHash}`,
          '--no-first-run',
          '--no-default-browser-check',
          '--new-window',
          googleUrl,
        ],
        { stdio: 'ignore' },
      )
      const startedAt = Date.now()
      child.on('error', (e) => {
        log(`spawn: ${e.message}`)
        me.finish(null)
      })
      // 瀏覽器被使用者關掉 = 取消。幾秒內就結束的是把網址交給了已經開著的同一個設定檔視窗
      // （例如上次 App 當掉留下的），那個視窗沒有導到本機的設定，接不到回呼 → 回傳 'busy' 請使用者先關掉它
      child.on('exit', () => {
        if (done) return
        if (Date.now() - startedAt > 5000) return me.finish(false)
        log('browser handed off to an existing window')
        child = null // 不要去關到使用者開著的那個視窗
        me.finish('busy')
      })
      log(`started ${path.basename(exe)}`)
    })
    current = me
  })
}

module.exports = { login, cancel, findBrowser }
