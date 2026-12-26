// osascript -l JavaScript rotate.js [0|90|180|270|next]: print the displays' rotation, or set the tablet's own (next: a quarter turn on), as the Displays settings do (MonitorPanel).
ObjC.import('CoreGraphics');
ObjC.import('Foundation');
function run(argv) {
  var b = $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MonitorPanel.framework'), o = ['MonitorPanel ' + b.load];
  var m = $.NSClassFromString('MPDisplayMgr').alloc.init, a = m.displays;
  for (var i = 0; i < a.count; i++) {
    var p = a.objectAtIndex(i), v = function (k) { try { return ObjC.deepUnwrap(p.valueForKey(k)); } catch (e) { return '?'; } };
    o.push('display ' + i + ' id ' + v('displayID') + ' orientation ' + v('orientation') + ' can change ' + v('canChangeOrientation') + ' built in ' + v('isBuiltIn'));
    if (argv.length && ($.CGDisplayIsBuiltin(v('displayID')) || $.CGDisplayVendorNumber(v('displayID')) == 0x55D8)) { var to = argv[0] == 'next' ? (Number(v('orientation')) + 90) % 360 : parseInt(argv[0]); p.setValueForKey($.NSNumber.numberWithInt(to), 'orientation'); delay(2); o.push('now ' + v('orientation')); }
    o.push('CGDisplayRotation ' + $.CGDisplayRotation(v('displayID')));
  }
  return o.join('\n');
}
