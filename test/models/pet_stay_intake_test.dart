import 'package:flutter_test/flutter_test.dart';
import 'package:ngam/models/pet_stay_intake.dart';

void main() {
  group('PetProfileEntry species-smart validation & serialization', () {
    test('bird, small_pet, and reptile pass validation without mammal-only fields', () {
      for (final sp in ['bird', 'small_pet', 'reptile']) {
        final pet = PetProfileEntry(
          species: sp,
          name: 'Kiwi',
          age: '1 year',
          fleaFreeConfirmed: true,
          dietType: 'own_food',
          housingPreference: 'bring_own_cage',
        );
        expect(
          pet.validate(0, requireVaccination: true, requireNeutered: true),
          isNull,
          reason: '$sp should not fail on mammal-only breed/gender/neutered/vaccine checks',
        );
      }
    });

    test('dog and cat enforce vaccination and neutered hotel policies', () {
      final dog = PetProfileEntry(
        species: 'dog',
        name: 'Mochi',
        breed: 'Corgi',
        petSize: 'medium',
        gender: 'male',
        neutered: false,
        age: '2 years',
        vaccinationStatus: 'not_vaccinated',
        fleaFreeConfirmed: true,
        dietType: 'own_food',
      );
      expect(dog.validate(0, requireNeutered: true), isNotNull);
      dog.neutered = true;
      expect(dog.validate(0, requireVaccination: true), isNotNull);
      dog.vaccinationStatus = 'up_to_date';
      expect(dog.validate(0, requireVaccination: true, requireNeutered: true), isNull);
    });

    test('enclosure acceptedSpecies restriction rejects unaccepted species', () {
      final dog = PetProfileEntry(
        species: 'dog',
        name: 'Rex',
        breed: 'Poodle',
        gender: 'male',
        neutered: true,
        age: '3 years',
        vaccinationStatus: 'up_to_date',
        fleaFreeConfirmed: true,
        dietType: 'own_food',
      );
      expect(dog.validate(0, acceptedSpecies: ['cat']), isNotNull);
      expect(dog.validate(0, acceptedSpecies: ['cat', 'dog']), isNull);
    });

    test('specialRequestKeysForSpecies adapts to dogs, reptiles, birds, and cats', () {
      final dogReqs = PetProfileEntry.specialRequestKeysForSpecies({'dog'});
      expect(dogReqs, contains('pet_req_daily_walk'));
      expect(dogReqs, isNot(contains('pet_req_temp_uv_check')));

      final reptileReqs = PetProfileEntry.specialRequestKeysForSpecies({'reptile'});
      expect(reptileReqs, contains('pet_req_temp_uv_check'));
      expect(reptileReqs, contains('pet_req_bring_own_cage'));
      expect(reptileReqs, isNot(contains('pet_req_daily_walk')));

      final catReqs = PetProfileEntry.specialRequestKeysForSpecies({'cat'});
      expect(catReqs, contains('pet_req_own_litter'));
      expect(catReqs, isNot(contains('pet_req_daily_walk')));
    });

    test('toJson and fromJson round-trip new size, housing, and microchip fields', () {
      final original = PetProfileEntry(
        species: 'reptile',
        name: 'Torty',
        breed: 'Sulcata Tortoise',
        petSize: 'small',
        age: '4 years',
        weightKg: '1.8',
        fleaFreeConfirmed: true,
        housingPreference: 'bring_own_cage',
        microchipOrTag: 'CHIP-8899',
        dietType: 'own_food',
        feedingSchedule: 'Greens at 9am',
      );
      final restored = PetProfileEntry.fromJson(original.toJson());
      expect(restored.species, 'reptile');
      expect(restored.petSize, 'small');
      expect(restored.housingPreference, 'bring_own_cage');
      expect(restored.microchipOrTag, 'CHIP-8899');
    });
  });
}
