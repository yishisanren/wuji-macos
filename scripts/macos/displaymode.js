// osascript -l JavaScript displaymode.js [W H PW PH]: list the display modes, or keep the one of W x H points and PW x PH pixels.
ObjC.import('CoreGraphics');
function run(argv) {
  var d = $.CGMainDisplayID();
  var s = function (m) { return $.CGDisplayModeGetWidth(m) + 'x' + $.CGDisplayModeGetHeight(m) + ' px ' + $.CGDisplayModeGetPixelWidth(m) + 'x' + $.CGDisplayModeGetPixelHeight(m) + ' @' + $.CGDisplayModeGetRefreshRate(m); };
  var k = $.NSDictionary.dictionaryWithObjectForKey(true, 'kCGDisplayResolution');
  var a = ObjC.castRefToObject($.CGDisplayCopyAllDisplayModes(d, k)), o = ['now ' + s($.CGDisplayCopyDisplayMode(d))];
  for (var i = 0; i < a.count; i++) {
    var m = a.objectAtIndex(i), t = s(m);
    if (argv.length == 0) o.push(t);
    else if (t.indexOf(argv[0] + 'x' + argv[1] + ' px ' + argv[2] + 'x' + argv[3] + ' ') == 0) {
      // Not CGDisplaySetDisplayMode: its mode ends with this process. 2 = kCGConfigurePermanently.
      var c = Ref();
      o.push('set ' + t + ' -> ' + [$.CGBeginDisplayConfiguration(c), $.CGConfigureDisplayWithDisplayMode(c[0], d, m, $()), $.CGCompleteDisplayConfiguration(c[0], 2)]);
      o.push('now ' + s($.CGDisplayCopyDisplayMode(d)));
      break;
    }
  }
  return o.join('\n');
}
