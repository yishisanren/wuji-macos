ObjC.import('CoreWLAN');
function run(a) {
  var i = $.CWWiFiClient.sharedWiFiClient.interface, e = Ref(), o = [];
  for (var t = 0; t < 3; t++) { var s = i.scanForNetworksWithNameError($(), e); if (s.isNil()) { o.push('nil'); continue; }
    var all = s.allObjects, c = {}; for (var k = 0; k < all.count; k++) { var n = all.objectAtIndex(k), nm = ObjC.unwrap(n.ssid) || '?'; c[n.wlanChannel.channelNumber] = (c[n.wlanChannel.channelNumber] || 0) + 1; if (/fan/i.test(nm)) o.push(nm + ' rssi ' + n.rssiValue + ' ch ' + n.wlanChannel.channelNumber); }
    o.push('channels ' + JSON.stringify(c)); }
  return o.join('\n');
}
