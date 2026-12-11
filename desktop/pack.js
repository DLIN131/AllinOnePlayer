// 打包 Windows 版：node pack.js [輸出資料夾]
// 先打包到 <輸出資料夾>/.staging，成功後才換掉舊的程式；
// 程式資料夾裡的使用者資料（KEEP：紀錄備份、下載）會搬到新版裡，不會被刪掉。
const { packager } = require('@electron/packager')
const path = require('path')
const fs = require('fs')

const out = process.argv[2] || 'dist'
const staging = path.join(out, '.staging')
const version = process.env.APP_VERSION || require('./package.json').version

// 打包版把資料放在 exe 旁邊（見 paths.js）
const KEEP = ['backup', 'downloads']

/** 用新打包好的 staged 換掉 target，保留 KEEP 裡的資料夾 */
function replace(staged, target) {
  const old = `${target}.old`
  fs.rmSync(old, { recursive: true, force: true })
  if (fs.existsSync(target)) {
    // 整個資料夾改名：裡面有檔案正被使用（程式還開著）會整個失敗，不會只刪一半
    try {
      fs.renameSync(target, old)
    } catch (err) {
      if (['EBUSY', 'EPERM', 'EACCES'].includes(err.code)) {
        throw new Error(`${target} 正在使用中，請先關掉 AllinOnePlayer 再打包一次（新版留在 ${staged}）`)
      }
      throw err
    }
  }
  fs.renameSync(staged, target)
  for (const name of KEEP) {
    const from = path.join(old, name)
    if (fs.existsSync(from)) fs.renameSync(from, path.join(target, name))
  }
  fs.rmSync(old, { recursive: true, force: true })
}

packager({
  dir: __dirname,
  name: 'AllinOnePlayer',
  platform: 'win32',
  arch: 'x64',
  out: staging,
  overwrite: true,
  // ffmpeg.exe 不能放在 asar 裡執行
  asar: { unpack: '**/*.exe' },
  icon: path.join(__dirname, 'src', 'icon.ico'),
  appVersion: version,
  win32metadata: { CompanyName: 'AllinOnePlayer', FileDescription: 'AllinOnePlayer', ProductName: 'AllinOnePlayer' },
  // 只排除專案根目錄的東西（路徑以 / 開頭、相對於專案資料夾）
  // downloads、backup 是開發時放在專案資料夾的下載和紀錄備份（見 paths.js），不能打包進去
  ignore: [
    /^\/dist($|\/)/,
    /^\/out($|\/)/,
    /^\/downloads($|\/)/,
    /^\/backup($|\/)/,
    /^\/tools($|\/)/,
    /^\/pack\.js$/,
    /^\/\.gitignore$/,
    // hls.js 附了十幾種建置版本和原始碼（約 20 MB），只需要 hls.min.js
    /^\/node_modules\/hls\.js\/(?!package\.json$|dist$|dist\/hls\.min\.js$)/,
  ],
})
  .then(([staged]) => {
    // Chromium 介面語言檔只留中文和英文（其他語言約 40 MB，程式用不到）
    const keep = new Set(['en-US.pak', 'zh-TW.pak', 'zh-CN.pak'])
    const locales = path.join(staged, 'locales')
    for (const f of fs.readdirSync(locales)) if (!keep.has(f)) fs.rmSync(path.join(locales, f))
    fs.writeFileSync(path.join(staged, 'version.txt'), version)

    const appPath = path.join(out, path.basename(staged))
    replace(staged, appPath)
    fs.rmSync(staging, { recursive: true, force: true })
    console.log(`打包完成：${appPath}（v${version}）`)
  })
  .catch((err) => {
    console.error(err.message || err)
    process.exit(1)
  })
