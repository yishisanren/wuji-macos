ObjC.import('CoreWLAN');
function run(a) {
  var i = $.CWWiFiClient.sharedWiFiClient.interface, e = Ref(), o = [], best = null, seen = [];
  for (var t = 0; t < 4 && !best; t++) {
    var s = i.scanForNetworksWithNameError($(a[0]), e);
    if (s.isNil()) { o.push('scan nil ' + (e[0] && !e[0].isNil() ? e[0].description.js : '')); continue; }
    var all = s.allObjects;
    for (var k = 0; k < all.count; k++) { var n = all.objectAtIndex(k); if (!best || n.rssiValue > best.rssiValue) best = n; }
  }
  if (!best) return o.concat('not found').join('\n');
  o.push('found rssi ' + best.rssiValue + ' ch ' + best.wlanChannel.channelNumber + ' wpa2 ' + best.supportsSecurity(4) + ' wpa3 ' + best.supportsSecurity(11) + ' wpa2/3 ' + best.supportsSecurity(12));
  var e2 = Ref(), ok = i.associateToNetworkPasswordError(best, $(a[1]), e2);
  o.push('associate ' + ok + ' ' + (e2[0] && !e2[0].isNil() ? e2[0].description.js : ''));
  return o.join('\n');
}
