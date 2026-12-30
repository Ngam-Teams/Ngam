import 'package:easy_localization/easy_localization.dart';

/// Structured pet boarding profile for all Pet Hotel stays (cats, dogs,
/// rabbits, birds, small pets, reptiles, and other companion animals).
/// Stored inside `bookings.booking_metadata['pet_profiles']` so both the
/// customer ticket and the Ngam Business merchant dashboard receive complete,
/// species-appropriate animal care details.
class PetProfileEntry {
  String species; // 'cat' | 'dog' | 'rabbit' | 'bird' | 'small_pet' | 'reptile' | 'other'
  String speciesOther;
  String name;
  String breed;
  String petSize; // 'small' | 'medium' | 'large' | 'giant' | ''
  String gender; // 'male' | 'female' | ''
  bool? neutered; // true | false | null (unselected / N/A)
  String age;
  String weightKg;
  String vaccinationStatus; // 'up_to_date' | 'incomplete' | 'not_vaccinated' | ''
  String vaccineCardUrl;
  bool fleaFreeConfirmed;
  String housingPreference; // 'hotel_enclosure' | 'bring_own_cage'
  String microchipOrTag;
  String dietType; // 'own_food' | 'hotel_food' | 'mixed'
  String feedingSchedule;
  Set<String> temperaments;
  String medicalNotes;

  PetProfileEntry({
    this.species = 'cat',
    this.speciesOther = '',
    this.name = '',
    this.breed = '',
    this.petSize = '',
    this.gender = '',
    this.neutered,
    this.age = '',
    this.weightKg = '',
    this.vaccinationStatus = '',
    this.vaccineCardUrl = '',
    this.fleaFreeConfirmed = false,
    this.housingPreference = 'hotel_enclosure',
    this.microchipOrTag = '',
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
    'reptile',
    'other',
  ];

  static const List<String> petSizeOptions = [
    'small',
    'medium',
    'large',
    'giant',
  ];

  static const List<String> housingOptions = [
    'hotel_enclosure',
    'bring_own_cage',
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

  /// Default broad set of Pet Hotel special request keys (for backwards compatibility).
  static const List<String> petSpecialRequestKeys = [
    'pet_req_daily_photo_video',
    'pet_req_playtime',
    'pet_req_grooming_addon',
    'pet_req_separate_feeding',
    'pet_req_medication_care',
    'pet_req_pet_taxi',
    'pet_req_daily_walk',
    'pet_req_own_litter',
    'pet_req_temp_uv_check',
    'pet_req_bring_own_cage',
  ];

  /// Species-adaptive special requests so dog owners see Daily Walk, reptile
  /// owners see Temperature & UV Check, bird/small-pet owners see Own Habitat,
  /// and cat/rabbit owners see Own Litter / Bedding.
  static List<String> specialRequestKeysForSpecies(Set<String> speciesSet) {
    final normalized = speciesSet
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();

    final keys = <String>[
      'pet_req_daily_photo_video',
      'pet_req_playtime',
      'pet_req_separate_feeding',
      'pet_req_medication_care',
      'pet_req_grooming_addon',
      'pet_req_pet_taxi',
    ];

    if (normalized.isEmpty || normalized.contains('dog')) {
      keys.add('pet_req_daily_walk');
    }
    if (normalized.isEmpty ||
        normalized.contains('cat') ||
        normalized.contains('rabbit') ||
        normalized.contains('small_pet')) {
      keys.add('pet_req_own_litter');
    }
    if (normalized.contains('reptile')) {
      keys.add('pet_req_temp_uv_check');
    }
    if (normalized.contains('bird') ||
        normalized.contains('small_pet') ||
        normalized.contains('reptile') ||
        normalized.contains('rabbit')) {
      keys.add('pet_req_bring_own_cage');
    }
    return keys;
  }

  // ── Species-Smart Capabilities ──────────────────────────────────────────────
  /// Only cats & dogs have routine core boarding vaccines (FVRCP / DHPPi / Rabies).
  bool get isMammalWithVaccine => species == 'cat' || species == 'dog';

  /// Neutered / spayed status is standard for cats, dogs, and rabbits (not birds/reptiles/hamsters).
  bool get supportsNeutered =>
      species == 'cat' || species == 'dog' || species == 'rabbit';

  /// Gender is commonly known for cats, dogs, and rabbits; optional for birds/small pets/reptiles.
  bool get requiresGender =>
      species == 'cat' || species == 'dog' || species == 'rabbit';

  /// Breed is required for cats/dogs, optional (subtype) for rabbits, birds, small pets & reptiles.
  bool get requiresBreed => species == 'cat' || species == 'dog';

  /// Pet size tiers apply meaningfully to dogs, cats, rabbits, and other medium/large pets.
  bool get supportsPetSize =>
      species == 'dog' ||
      species == 'cat' ||
      species == 'rabbit' ||
      species == 'other';

  /// Rabbits, birds, small pets, and reptiles frequently board in their own carrier/cage/terrarium.
  bool get supportsOwnHabitat =>
      species == 'rabbit' ||
      species == 'bird' ||
      species == 'small_pet' ||
      species == 'reptile' ||
      species == 'other';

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
          'Husky',
          'Beagle',
          'Local / Mixed',
        ];
      case 'rabbit':
        return const [
          'Holland Lop',
          'Netherland Dwarf',
          'Lionhead',
          'Mini Rex',
          'Local / Mixed',
        ];
      case 'bird':
        return const [
          'Budgie',
          'Cockatiel',
          'Lovebird',
          'Conure',
          'African Grey',
          'Macaw',
          'Finch / Canary',
        ];
      case 'small_pet':
        return const [
          'Syrian Hamster',
          'Dwarf Hamster',
          'Guinea Pig',
          'Sugar Glider',
          'Hedgehog',
          'Chinchilla',
          'Ferret',
        ];
      case 'reptile':
        return const [
          'Sulcata Tortoise',
          'Red-Eared Slider',
          'Leopard Gecko',
          'Bearded Dragon',
          'Ball Python',
          'Iguana',
        ];
      default:
        return const [];
    }
  }

  /// Validates all mandatory animal fields for a single pet profile using
  /// species-appropriate rules (so birds, hamsters, and tortoises are never
  /// unfairly blocked on mammal-only fields like neutering or core vaccines).
  String? validate(
    int index, {
    bool requireVaccination = false,
    bool requireNeutered = false,
    List<String>? acceptedSpecies,
  }) {
    final petNum = '${index + 1}';
    if (species.trim().isEmpty) {
      return 'pet_stay.err_species_required'.tr(args: [petNum]);
    }
    if (species == 'other' && speciesOther.trim().isEmpty) {
      return 'pet_stay.err_species_other_required'.tr(args: [petNum]);
    }
    if (acceptedSpecies != null && acceptedSpecies.isNotEmpty) {
      final allowed = acceptedSpecies.map((e) => e.trim().toLowerCase()).toSet();
      if (!allowed.contains(species.trim().toLowerCase())) {
        return 'pet_stay.err_species_not_accepted'.tr(args: [displaySpecies]);
      }
    }
    if (name.trim().isEmpty) {
      return 'pet_stay.err_name_required'.tr(args: [petNum]);
    }
    if (requiresBreed && breed.trim().isEmpty) {
      return 'pet_stay.err_breed_required'.tr(args: [petNum]);
    }
    if (requiresGender && gender != 'male' && gender != 'female') {
      return 'pet_stay.err_gender_required'.tr(args: [petNum]);
    }
    if (supportsNeutered) {
      if (neutered == null) {
        return 'pet_stay.err_neutered_required'.tr(args: [petNum]);
      }
      if (requireNeutered && neutered == false) {
        return 'pet_stay.err_neutered_policy_blocked'.tr(args: [name.trim()]);
      }
    }
    if (age.trim().isEmpty) {
      return 'pet_stay.err_age_required'.tr(args: [petNum]);
    }
    if (isMammalWithVaccine) {
      if (vaccinationStatus.trim().isEmpty) {
        return 'pet_stay.err_vaccine_required'.tr(args: [petNum]);
      }
      if (requireVaccination && vaccinationStatus != 'up_to_date') {
        return 'pet_stay.err_vaccine_policy_blocked'.tr(args: [name.trim()]);
      }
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

  String get displaySize =>
      petSize.isNotEmpty ? 'pet_stay.size_$petSize'.tr() : '';

  String get displayHousing => housingPreference.isNotEmpty
      ? 'pet_stay.housing_$housingPreference'.tr()
      : '';

  String get displayGender =>
      gender.isNotEmpty ? 'pet_stay.gender_$gender'.tr() : '';

  String get displayNeutered => neutered == null
      ? ''
      : (neutered! ? 'pet_stay.neutered_yes'.tr() : 'pet_stay.neutered_no'.tr());

  String get displayVaccination => vaccinationStatus.isNotEmpty
      ? 'pet_stay.vaccine_$vaccinationStatus'.tr()
      : '';

  String get displayDiet =>
      dietType.isNotEmpty ? 'pet_stay.diet_$dietType'.tr() : '';

  String toCompactSummary() {
    final parts = <String>[
      name.trim(),
      displaySpecies,
      breed.trim(),
      displaySize,
      displayGender,
      displayNeutered,
      if (age.trim().isNotEmpty) age.trim(),
      if (weightKg.trim().isNotEmpty) '${weightKg.trim()}kg',
      displayVaccination,
      if (housingPreference == 'bring_own_cage') displayHousing,
      displayDiet,
    ];
    return parts.where((p) => p.isNotEmpty && p != '-').join(' • ');
  }

  Map<String, dynamic> toJson() => {
        'species': species,
        if (species == 'other' && speciesOther.trim().isNotEmpty)
          'species_other': speciesOther.trim(),
        'name': name.trim(),
        if (breed.trim().isNotEmpty) 'breed': breed.trim(),
        if (petSize.trim().isNotEmpty) 'pet_size': petSize.trim(),
        if (gender.trim().isNotEmpty) 'gender': gender,
        if (neutered != null) 'neutered': neutered,
        'age': age.trim(),
        if (weightKg.trim().isNotEmpty) 'weight_kg': weightKg.trim(),
        if (vaccinationStatus.trim().isNotEmpty)
          'vaccinated': vaccinationStatus,
        if (vaccineCardUrl.trim().isNotEmpty)
          'vaccine_card_url': vaccineCardUrl.trim(),
        'flea_free': fleaFreeConfirmed,
        if (supportsOwnHabitat && housingPreference.trim().isNotEmpty)
          'housing_preference': housingPreference.trim(),
        if (microchipOrTag.trim().isNotEmpty)
          'microchip_tag': microchipOrTag.trim(),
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
        ? rawTemp
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet()
        : <String>{};
    return PetProfileEntry(
      species: (map['species'] ?? 'cat').toString().trim(),
      speciesOther: (map['species_other'] ?? '').toString().trim(),
      name: (map['name'] ?? '').toString().trim(),
      breed: (map['breed'] ?? '').toString().trim(),
      petSize: (map['pet_size'] ?? '').toString().trim(),
      gender: (map['gender'] ?? '').toString().trim(),
      neutered: map['neutered'] is bool ? map['neutered'] as bool : null,
      age: (map['age'] ?? '').toString().trim(),
      weightKg: (map['weight_kg'] ?? '').toString().trim(),
      vaccinationStatus: (map['vaccinated'] ?? '').toString().trim(),
      vaccineCardUrl: (map['vaccine_card_url'] ?? '').toString().trim(),
      fleaFreeConfirmed: map['flea_free'] == true,
      housingPreference:
          (map['housing_preference'] ?? 'hotel_enclosure').toString().trim(),
      microchipOrTag: (map['microchip_tag'] ?? '').toString().trim(),
      dietType: (map['diet_type'] ?? 'own_food').toString().trim(),
      feedingSchedule: (map['feeding_schedule'] ?? '').toString().trim(),
      temperaments: temps,
      medicalNotes: (map['medical_allergies'] ?? '').toString().trim(),
    );
  }
}
