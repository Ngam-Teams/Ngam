import 'package:flutter_test/flutter_test.dart';
import 'package:ngam/utils/stay_display_helper.dart';

void main() {
  group('StayDisplayHelper', () {
    test('single whole-unit homestay without custom name hides filler name and shows specs', () {
      final legacyRoom = <String, dynamic>{
        'id': 'room_1',
        'unit_mode': 'whole_unit',
        'name': 'Homestay Je', // legacy filler name with no is_custom_name flag
        'units_count': 1,
        'bedrooms': 3,
        'bathrooms': 2,
        'max_guests': 8,
      };

      expect(
        StayDisplayHelper.isSingleWholeUnit(
          room: legacyRoom,
          activeRoomTypesCount: 1,
        ),
        isTrue,
      );
      expect(
        StayDisplayHelper.hasDistinctCustomUnitName(
          room: legacyRoom,
          businessName: 'Homestay Saya',
          activeRoomTypesCount: 1,
        ),
        isFalse,
      );
      expect(
        StayDisplayHelper.resolveUnitDisplayTitle(
          room: legacyRoom,
          businessName: 'Homestay Saya',
          activeRoomTypesCount: 1,
          wholeUnitLabel: 'Unit Penuh',
          bedroomsLabel: '3 Bilik Tidur',
        ),
        equals('Homestay Saya'),
      );
      expect(
        StayDisplayHelper.resolveDiscoveryCardSubtitle(
          room: legacyRoom,
          businessName: 'Homestay Saya',
          activeRoomTypesCount: 1,
          unitModeLabel: 'Unit Penuh',
          capacityLabel: '8 Tetamu',
          bedroomsLabel: '3 Bilik Tidur',
          bathroomsLabel: '2 Bilik Air',
        ),
        equals('Unit Penuh • 3 Bilik Tidur • 2 Bilik Air • 8 Tetamu'),
      );
    });

    test('explicitly named custom whole-unit or multi-unit property shows custom label', () {
      final poolVilla = <String, dynamic>{
        'id': 'room_2',
        'unit_mode': 'whole_unit',
        'name': 'Vila Kolam',
        'is_custom_name': true,
        'bed_type': '2 King, 1 Queen',
        'units_count': 1,
        'bedrooms': 3,
        'bathrooms': 2,
        'max_guests': 8,
      };

      expect(
        StayDisplayHelper.hasDistinctCustomUnitName(
          room: poolVilla,
          businessName: 'Desa Villas',
          activeRoomTypesCount: 2,
        ),
        isTrue,
      );
      expect(
        StayDisplayHelper.resolveUnitDisplayTitle(
          room: poolVilla,
          businessName: 'Desa Villas',
          activeRoomTypesCount: 2,
          wholeUnitLabel: 'Unit Penuh',
        ),
        equals('Vila Kolam'),
      );
      expect(
        StayDisplayHelper.resolveDiscoveryCardSubtitle(
          room: poolVilla,
          businessName: 'Desa Villas',
          activeRoomTypesCount: 2,
          unitModeLabel: 'Unit Penuh',
          capacityLabel: '8 Tetamu',
          bedroomsLabel: '3 Bilik Tidur',
          bathroomsLabel: '2 Bilik Air',
        ),
        equals('Vila Kolam • 2 King, 1 Queen'),
      );
    });

    test('hotel room listing always shows room name and bed summary', () {
      final hotelRoom = <String, dynamic>{
        'id': 'room_3',
        'unit_mode': 'room',
        'name': 'Deluxe King',
        'bed_type': '1 King',
        'units_count': 5,
        'max_guests': 2,
      };

      expect(
        StayDisplayHelper.isSingleWholeUnit(
          room: hotelRoom,
          activeRoomTypesCount: 1,
        ),
        isFalse,
      );
      expect(
        StayDisplayHelper.resolveDiscoveryCardSubtitle(
          room: hotelRoom,
          businessName: 'Grand Hotel',
          activeRoomTypesCount: 1,
          unitModeLabel: 'Bilik',
          capacityLabel: '2 Tetamu',
        ),
        equals('Deluxe King • 1 King'),
      );
    });

    test('shouldShowScarcityBadge suppresses urgency for 1-unit stays and shows for multi-unit stays', () {
      // Single-unit homestay: NEVER show "Only 1 left"
      expect(
        StayDisplayHelper.shouldShowScarcityBadge(
          totalUnits: 1,
          remainingUnits: 1,
        ),
        isFalse,
      );
      // Multi-unit stay running low: show scarcity
      expect(
        StayDisplayHelper.shouldShowScarcityBadge(
          totalUnits: 2,
          remainingUnits: 1,
        ),
        isTrue,
      );
      expect(
        StayDisplayHelper.shouldShowScarcityBadge(
          totalUnits: 5,
          remainingUnits: 2,
        ),
        isTrue,
      );
      // Plenty of stock left or sold out: hide scarcity
      expect(
        StayDisplayHelper.shouldShowScarcityBadge(
          totalUnits: 5,
          remainingUnits: 3,
        ),
        isFalse,
      );
      expect(
        StayDisplayHelper.shouldShowScarcityBadge(
          totalUnits: 5,
          remainingUnits: 0,
        ),
        isFalse,
      );
    });

    test('resolveHeroImages & resolvePrimaryImage inherit property cover and gallery when room photo is empty', () {
      final roomWithoutPhotos = <String, dynamic>{
        'id': 'room_1',
        'unit_mode': 'whole_unit',
        'name': 'Homestay Saya',
      };
      final gallery = <Map<String, dynamic>>[
        {'url': 'https://media.ngam.dev/g1.jpg', 'category': 'living_room'},
        {'url': 'https://media.ngam.dev/g2.jpg', 'category': 'bedroom'},
      ];

      final heroes = StayDisplayHelper.resolveHeroImages(
        room: roomWithoutPhotos,
        shopCoverUrl: 'https://media.ngam.dev/cover.jpg',
        propertyGallery: gallery,
        shopLogoUrl: 'https://media.ngam.dev/logo.jpg',
      );
      expect(
        heroes,
        equals([
          'https://media.ngam.dev/cover.jpg',
          'https://media.ngam.dev/g1.jpg',
          'https://media.ngam.dev/g2.jpg',
        ]),
      );

      expect(
        StayDisplayHelper.resolvePrimaryImage(
          room: roomWithoutPhotos,
          shopCoverUrl: '',
          propertyGallery: gallery,
        ),
        equals('https://media.ngam.dev/g1.jpg'),
      );

      final roomWithCustomPhoto = <String, dynamic>{
        'id': 'room_2',
        'image_url': 'https://media.ngam.dev/room_main.jpg',
        'gallery_urls': ['https://media.ngam.dev/room_extra.jpg'],
      };
      expect(
        StayDisplayHelper.resolveHeroImages(
          room: roomWithCustomPhoto,
          shopCoverUrl: 'https://media.ngam.dev/cover.jpg',
          propertyGallery: gallery,
        ),
        equals([
          'https://media.ngam.dev/room_main.jpg',
          'https://media.ngam.dev/room_extra.jpg',
        ]),
      );
    });
  });
}
