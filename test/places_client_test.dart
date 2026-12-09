import 'package:dmm_delivery/services/places_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

// The shape places:autocomplete (Places API New) answers with.
Map<String, dynamic> prediction(String id, String main, String secondary, List<String> types) => {
  'placePrediction': {
    'placeId': id,
    'text': {'text': '$main, $secondary'},
    'structuredFormat': {
      'mainText': {'text': main},
      'secondaryText': {'text': secondary},
    },
    'types': types,
  },
};

void main() {
  test('reads street addresses and businesses, without the country', () {
    final suggestions = PlaceSuggestion.fromResponse({
      'suggestions': [
        prediction('a', '12 Gordon Road', 'Mosgiel, New Zealand', ['street_address', 'geocode']),
        prediction('b', 'Countdown Mosgiel', 'Gordon Road, Mosgiel, New Zealand', [
          'supermarket',
          'store',
          'establishment',
          'point_of_interest',
        ]),
        {'queryPrediction': {}}, // a search phrase, not a place: skipped
      ],
    });

    expect([for (final s in suggestions) s.mainText], ['12 Gordon Road', 'Countdown Mosgiel']);
    expect(suggestions.first.secondaryText, 'Mosgiel');
    expect(suggestions.first.business, isFalse);
    expect(suggestions.last.business, isTrue);
  });

  test('no suggestions in the answer is an empty list, not an error', () {
    expect(PlaceSuggestion.fromResponse({}), isEmpty);
  });

  test('the picked place gives the full address, and a name only for a business', () {
    final json = {
      'formattedAddress': '12 Gordon Road, Mosgiel 9024, New Zealand',
      'displayName': {'text': 'Countdown Mosgiel'},
    };

    final shop = PlaceDetails.fromResponse(json, business: true)!;
    final house = PlaceDetails.fromResponse(json, business: false)!;

    expect(shop.address, '12 Gordon Road, Mosgiel 9024');
    expect(shop.name, 'Countdown Mosgiel');
    expect(house.name, isNull);
    expect(PlaceDetails.fromResponse({}, business: true), isNull);
  });

  test('suggestions start at three characters', () {
    expect(AddressText.worthSearching('12'), isFalse);
    expect(AddressText.worthSearching(' 12 G'), isTrue);
  });

  test('suggestions lean towards the middle of the route, ignoring unpinned stops', () {
    final centre = AddressText.centreOf(const [LatLng(-45.0, 170.0), LatLng(-46.0, 171.0), LatLng(0, 0)])!;

    expect(centre.latitude, closeTo(-45.5, 1e-9));
    expect(centre.longitude, closeTo(170.5, 1e-9));
    expect(AddressText.centreOf(const [LatLng(0, 0)]), isNull);
  });
}
