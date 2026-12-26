ObjC.import('IOBluetooth');
function run(a) {
  ObjC.bindFunction('IOBluetoothPreferenceGetControllerPowerState', ['int', []]);
  ObjC.bindFunction('IOBluetoothPreferenceSetControllerPowerState', ['void', ['int']]);
  ObjC.bindFunction('IOBluetoothPreferencesAvailable', ['int', []]);
  var o = ['available ' + $.IOBluetoothPreferencesAvailable() + ' power ' + $.IOBluetoothPreferenceGetControllerPowerState()];
  if (a[0] == 'on') { $.IOBluetoothPreferenceSetControllerPowerState(1); delay(5); o.push('power ' + $.IOBluetoothPreferenceGetControllerPowerState()); }
  return o.join('\n');
}
