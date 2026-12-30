// Where CUSTOMER is on the test street. tool/scenario passes STREET ("name=latitude|name=latitude"),
// which comes from the backend's tool/local_test_street.py, so the street is written down only once.
var METERS_PER_DEGREE = 111195
var latitude = null
STREET.split('|').forEach(function (entry) {
  var parts = entry.split('=')
  if (parts[0] === CUSTOMER) latitude = parseFloat(parts[1])
})
if (latitude === null) throw new Error('No customer called "' + CUSTOMER + '". Run tool/scenario to see the names.')

output.van = {
  at: latitude.toFixed(6),
  wobble: (latitude + 5 / METERS_PER_DEGREE).toFixed(6),
  away: (latitude + 500 / METERS_PER_DEGREE).toFixed(6),
  lng: '170.500000',
}
