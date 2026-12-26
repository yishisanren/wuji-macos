ObjC.import('CoreWLAN');
function run(a) {
  var i = $.CWWiFiClient.sharedWiFiClient.interface, o = [];
  o.push('name ' + i.interfaceName.js + ' power ' + i.powerOn + ' service ' + i.serviceActive + ' mode ' + i.interfaceMode + ' phy ' + i.activePHYMode + ' country ' + ObjC.unwrap(i.countryCode));
  if (a[0] == 'on') { var e = Ref(); o.push('set ' + i.setPowerError(true, e) + ' ' + (e[0] && !e[0].isNil() ? e[0].description.js : '')); delay(2); o.push('power ' + i.powerOn); }
  return o.join('\n');
}
