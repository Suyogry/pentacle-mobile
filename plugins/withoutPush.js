// A personal build without push (apple.pushEnvironment 'none'): Expo applies
// the notifications plugin by default because the package is installed, and
// that plugin adds the APNs entitlement a free Apple team cannot sign. This
// plugin is registered before Expo's defaults, so its mod runs after theirs
// and removes the entitlement again.
const { withEntitlementsPlist } = require('expo/config-plugins');

module.exports = function withoutPush(config) {
  return withEntitlementsPlist(config, mod => {
    delete mod.modResults['aps-environment'];
    return mod;
  });
};
