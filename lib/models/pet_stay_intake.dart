import 'package:easy_localization/easy_localization.dart';

/// Structured mandatory pet boarding profile for Cat Hotel & Pet Hotel stays.
/// Stored inside `bookings.booking_metadata['pet_profiles']` so both the
/// customer ticket and the Ngam Business merchant dashboard receive full,
/// safety-critical animal care details (species, breed, gender, neutered,
/// age/weight, vaccination, flea-free check, diet/feeding, temperament, meds).
class PetProfileEntry {
  String species; // 'cat' | 'dog' | 'rabbit' | 'bird' | 'small_pet' | 'other'
  String speciesOther;
  String name;
  String breed;
  String gender; // 'male' | 'female' | ''
  bool? neutered; // true | false | null (unselected)
  String age;
  String weightKg;
  String vaccinationStatus; // 'up_to_date' | 'incomplete' | 'not_vaccinated' | ''
  String vaccineCardUrl;
  bool fleaFreeConfirmed;
  String dietType; // 'own_food' | 'hotel_food' | 'mixed'
  String feedingSchedule;
  Set<String> temperaments;
  String medicalNotes;

  PetProfileEntry({
    this.species = 'cat',
    this.speciesOther = '',
    this.name = '',
    this.breed = '',
    this.gender = '',
    this.neutered,
    this.age = '',
    this.weightKg = '',
    this.vaccinationStatus = '',
    this.vaccineCardUrl = '',
    this.fleaFreeConfirmed = false,
    this.dietType = 'own_food',
    this.feedingSchedule = '',
    Set<String>? temperaments,
    this.medicalNotes = '',
  }) : temperaments = temperaments ?? <String>{};

  static const List<String> speciesOptions = [
    'cat',
    'dog',
    'rabbit',
    'bird',
    'small_pet',
    'other',
  ];

  static const List<String> genderOptions = ['male', 'female'];

  static const List<String> vaccinationOptions = [
    'up_to_date',
    'incomplete',
    'not_vaccinated',
  ];

  static const List<String> dietOptions = [
    'own_food',
    'hotel_food',
    'mixed',
  ];

  static const List<String> temperamentOptions = [
    'friendly',
    'playful',
    'shy',
    'cautious',
    'solo_only',
  ];

  static const List<String> petSpecialRequestKeys = [
    'pet_req_daily_photo_video',
    'pet_req_playtime',
    'pet_req_grooming_addon',
    'pet_req_separate_feeding',
    'pet_req_medication_care',
    'pet_req_own_litter',
  ];

  static List<String> quickBreedsForSpecies(String species) {
    switch (species) {
      case 'cat':
        return const [
          'Domestic Short Hair (DSH)',
          'British Shorthair',
          'Persian',
          'Maine Coon',
          'Scottish Fold',
          'Munchkin',
          'Ragdoll',
          'Bengal',
          'Siamese',
        ];
      case 'dog':
        return const [
          'Poodle',
          'Shih Tzu',
          'Pomeranian',
          'Corgi',
          'Golden Retriever',
          'Maltese',
          'Local / Mixed',
        ];
      case 'rabbit':
        return const [
          'Holland Lop',
          'Netherland Dwarf',
          'Lionhead',
          'Local / Mixed',
        ];
      default:
        return const [];
    }
  }

  /// Validates all mandatory animal fields for a single pet profile.
  /// Returns a localized error message if anything required is missing, or `null` if valid.
  String? validate(int index, {bool requireVaccination = false, bool requireNeutered = false}) {
    final petNum = '${index + 1}';
    if (species.trim().isEmpty) {
      return 'pet_stay.err_species_required'.tr(args: [petNum]);
    }
    if (species == 'other' && speciesOther.trim().isEmpty) {
      return 'pet_stay.err_species_other_required'.tr(args: [petNum]);
    }
    if (name.trim().isEmpty) {
      return 'pet_stay.err_name_required'.tr(args: [petNum]);
    }
    if (breed.trim().isEmpty) {
      return 'pet_stay.err_breed_required'.tr(args: [petNum]);
    }
    if (gender != 'male' && gender != 'female') {
      return 'pet_stay.err_gender_required'.tr(args: [petNum]);
    }
    if (neutered == null) {
      return 'pet_stay.err_neutered_required'.tr(args: [petNum]);
    }
    if (requireNeutered && neutered == false) {
      return 'pet_stay.err_neutered_policy_blocked'.tr(args: [name.trim()]);
    }
    if (age.trim().isEmpty) {
      return 'pet_stay.err_age_required'.tr(args: [petNum]);
    }
    if (vaccinationStatus.trim().isEmpty) {
      return 'pet_stay.err_vaccine_required'.tr(args: [petNum]);
    }
    if (requireVaccination && vaccinationStatus != 'up_to_date') {
      return 'pet_stay.err_vaccine_policy_blocked'.tr(args: [name.trim()]);
    }
    if (!fleaFreeConfirmed) {
      return 'pet_stay.err_flea_free_required'.tr(args: [petNum]);
    }
    if (dietType.trim().isEmpty) {
      return 'pet_stay.err_diet_required'.tr(args: [petNum]);
    }
    return null;
  }

  String get displaySpecies {
    if (species == 'other' && speciesOther.trim().isNotEmpty) {
      return speciesOther.trim();
    }
    return 'pet_stay.species_$species'.tr();
  }

  String get displayGender =>
      gender.isNotEmpty ? 'pet_stay.gender_$gender'.tr() : '-';

  String get displayNeutered => neutered == null
      ? '-'
      : (neutered! ? 'pet_stay.neutered_yes'.tr() : 'pet_stay.neutered_no'.tr());

  String get displayVaccination => vaccinationStatus.isNotEmpty
      ? 'pet_stay.vaccine_$vaccinationStatus'.tr()
      : '-';

  String get displayDiet =>
      dietType.isNotEmpty ? 'pet_stay.diet_$dietType'.tr() : '-';

  String toCompactSummary() {
    final parts = <String>[
      name.trim(),
      displaySpecies,
      breed.trim(),
      displayGender,
      displayNeutered,
      if (age.trim().isNotEmpty) age.trim(),
      if (weightKg.trim().isNotEmpty) '${weightKg.trim()}kg',
      displayVaccination,
      displayDiet,
    ];
    return parts.where((p) => p.isNotEmpty && p != '-').join(' • ');
  }

  Map<String, dynamic> toJson() => {
        'species': species,
        if (species == 'other' && speciesOther.trim().isNotEmpty)
          'species_other': speciesOther.trim(),
        'name': name.trim(),
        'breed': breed.trim(),
        'gender': gender,
        'neutered': neutered,
        'age': age.trim(),
        if (weightKg.trim().isNotEmpty) 'weight_kg': weightKg.trim(),
        'vaccinated': vaccinationStatus,
        if (vaccineCardUrl.trim().isNotEmpty)
          'vaccine_card_url': vaccineCardUrl.trim(),
        'flea_free': fleaFreeConfirmed,
        'diet_type': dietType,
        if (feedingSchedule.trim().isNotEmpty)
          'feeding_schedule': feedingSchedule.trim(),
        if (temperaments.isNotEmpty) 'temperament': temperaments.toList(),
        if (medicalNotes.trim().isNotEmpty)
          'medical_allergies': medicalNotes.trim(),
      };

  factory PetProfileEntry.fromJson(Map<String, dynamic> map) {
    final rawTemp = map['temperament'];
    final temps = rawTemp is List
        ? rawTemp.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toSet()
        : <String>{};
    return PetProfileEntry(
      species: (map['species'] ?? 'cat').toString().trim(),
      speciesOther: (map['species_other'] ?? '').toString().trim(),
      name: (map['name'] ?? '').toString().trim(),
      breed: (map['breed'] ?? '').toString().trim(),
      gender: (map['gender'] ?? '').toString().trim(),
      neutered: map['neutered'] is bool ? map['neutered'] as bool : null,
      age: (map['age'] ?? '').toString().trim(),
      weightKg: (map['weight_kg'] ?? '').toString().trim(),
      vaccinationStatus: (map['vaccinated'] ?? '').toString().trim(),
      vaccineCardUrl: (map['vaccine_card_url'] ?? '').toString().trim(),
      fleaFreeConfirmed: map['flea_free'] == true,
      dietType: (map['diet_type'] ?? 'own_food').toString().trim(),
      feedingSchedule: (map['feeding_schedule'] ?? '').toString().trim(),
      temperaments: temps,
      medicalNotes: (map['medical_allergies'] ?? '').toString().trim(),
    );
  }
}
