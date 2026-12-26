// osascript -l JavaScript mode.js COMMAND, as the console user: the display modes of the tablet's own screen. W H: points, in any order; the 2x mode
// that lies as the screen lies now is meant. W H PW PH: that one, whatever its pixels. HZ after them: at that rate, else at the one in use.
//   now                       the mode in use
//   find W H [PW PH [HZ]]     that mode, if there is one and no other display is connected
//   hold SECONDS W H ...      shows it while this process lives: WindowServer then goes back to what is saved, nothing is written
//   set|keep W H ...          set: until logout. keep: for good
//   kept W H HZ LOGIN USER    whether both files of settings, the login window's and the user's, have the own screen at W x H, 2x and HZ wherever it is the only one
//   list MAX MIN FILE HZ...   all modes, against what the limits (MAX times larger to 1/MIN) and the steps in the override FILE must give at each rate
ObjC.import('AppKit'); ObjC.import('CoreGraphics');
ObjC.bindFunction('alarm', ['uint32', ['uint32']]);
function own() {
  const all = $.NSScreen.screens;
  for (let i = 0; i < all.count; i++) {
    const d = Number(all.objectAtIndex(i).deviceDescription.objectForKey('NSScreenNumber').unsignedIntValue);
    if ($.CGDisplayIsBuiltin(d)) return d;
  }
  throw new Error('the tablet has no screen of its own here (mirrored?)');
}
const size = m => [$.CGDisplayModeGetWidth(m), $.CGDisplayModeGetHeight(m), $.CGDisplayModeGetPixelWidth(m), $.CGDisplayModeGetPixelHeight(m)].map(Number);
const text = (s, hz) => s[0] + 'x' + s[1] + ' px ' + s[2] + 'x' + s[3] + ' @' + Math.round(hz);
const long = s => s[0] < s[1] ? [s[1], s[0], s[3], s[2]] : s;
const hz = m => Number($.CGDisplayModeGetRefreshRate(m));
const lies = (d, s) => (Number($.CGDisplayRotation(d)) % 180 ? long(s) : [long(s)[1], long(s)[0], long(s)[3], long(s)[2]]);   // the panel is upright
const now = d => { const m = $.CGDisplayCopyDisplayMode(d); return text(long(size(m)), hz(m)); };
function modes(d) {
  const a = ObjC.castRefToObject($.CGDisplayCopyAllDisplayModes(d, $.NSDictionary.dictionaryWithObjectForKey(true, 'kCGDisplayResolution')));
  return Array.from({ length: a.count }, (_, i) => a.objectAtIndex(i));
}
function find(d, n) {
  const s = lies(d, n.length < 4 ? [n[0], n[1], 2 * n[0], 2 * n[1]] : n.slice(0, 4));
  const at = n[4] || hz($.CGDisplayCopyDisplayMode(d));
  return modes(d).find(m => text(size(m), hz(m)) === text(s, at));
}
function expected(d, max, min, file, rates) {
  const f = $.NSDictionary.dictionaryWithContentsOfFile(file), W = 1600, steps = [];
  if (f.isNil()) return null;
  const a = f.objectForKey('scale-resolutions');
  for (let i = 0; i < a.count; i++) steps.push(ObjC.unwrap(a.objectAtIndex(i).description).match(/0x(\w{8})(\w{8})/).slice(1).map(x => parseInt(x, 16)));
  const fit = steps.filter(s => s[0] * max >= W && s[0] <= W * min);     // SkyLight: 1/MIN <= panel / picture <= MAX
  const all = [[W / 2, 1280, W, 2560], [W, 2560, W, 2560]].concat(fit.map(s => [s[0] / 2, s[1] / 2, s[0], s[1]]), fit.filter(s => s[0] < W).map(s => [s[0], s[1], s[0], s[1]]));
  return rates.flatMap(r => all.map(s => text(lies(d, s), r)));
}
function kept(d, w, h, rate, files) {
  const me = ObjC.unwrap(ObjC.castRefToObject($.CFUUIDCreateString($(), $.CGDisplayCreateUUIDFromDisplayID(d)))), want = w + 'x' + h + ' 2x @' + rate;
  const is = e => { const i = e.CurrentInfo || {}; return Math.max(i.Wide, i.High) + 'x' + Math.min(i.Wide, i.High) + ' ' + i.Scale + 'x @' + Math.round(i.Hz); };
  const said = files.map(f => {
    const p = $.NSDictionary.dictionaryWithContentsOfFile(f);
    if (p.isNil()) return 'cannot be read';
    const configs = Object.values(ObjC.deepUnwrap(p)).flatMap(s => (s && s.Configs) || []).map(s => s.DisplayConfig || []), own = a => a.filter(e => e.UUID === me).map(is);
    const alone = own(configs.filter(s => s.length === 1).flat()), rest = own(configs.filter(s => s.length > 1).flat());
    return (!alone.length ? 'is not there alone' : (alone.every(t => t === want) ? 'ok' : 'WRONG') + ' alone ' + alone) + (rest.length ? ', with another display ' + rest : '');
  });
  return (said.length > 1 && said.every(t => t.startsWith('ok')) ? 'ok, ' : 'NO, ') + said.map((t, n) => (n ? 'user: ' : 'login window: ') + t).join('; ');
}
function run(argv) {
  const c = argv[0], n = (argv.slice(1).join(' ').match(/\d+/g) || []).map(Number);
  $.alarm(c === 'hold' ? n[0] + 10 : 10);             // also when a call into WindowServer never returns
  const d = own();
  if (c === 'kept') return kept(d, n[0], n[1], n[2], argv.slice(4));
  if (c === 'now') return now(d) + ' turned ' + Number($.CGDisplayRotation(d));
  if (c === 'list') {
    const have = modes(d).map(m => text(size(m), hz(m))), want = expected(d, n[0], n[1], argv[3], argv.slice(4)), rest = have.slice(), o = ['now ' + now(d) + ' turned ' + Number($.CGDisplayRotation(d))];
    if (!want) return o.concat(have, 'RESULT: not compared, there is no ' + argv[3]).join('\n');
    let missing = 0;
    for (const w of want) { const i = rest.indexOf(w); if (i < 0) missing++; else rest.splice(i, 1); o.push((i < 0 ? 'MISSING  ' : 'ok       ') + w); }
    for (const r of rest) o.push('EXTRA    ' + r);
    return o.concat('RESULT: ' + (missing || rest.length ? missing + ' missing, ' + rest.length + ' extra' : 'all ' + have.length + ' modes as expected')).join('\n');
  }
  if ((c === 'find' || c === 'hold') && ($.NSScreen.screens.count > 1 || $.CGDisplayIsInMirrorSet(d))) return 'unplug the other display first';
  const m = find(d, c === 'hold' ? n.slice(1) : n);
  if (!m) return 'no such mode';
  if (c === 'find') return text(long(size(m)), hz(m));
  let r;
  if (c === 'hold') r = [$.CGDisplaySetDisplayMode(d, m, $())];
  else {
    const g = Ref();
    r = [$.CGBeginDisplayConfiguration(g), $.CGConfigureDisplayWithDisplayMode(g[0], d, m, $()), $.CGCompleteDisplayConfiguration(g[0], c === 'keep' ? 2 : 1)];
  }
  const said = 'returned ' + r.map(Number) + ', now ' + now(d);
  if (c !== 'hold' || r.some(Number)) return said;
  console.log(said);
  for (;;) delay(1);
}
