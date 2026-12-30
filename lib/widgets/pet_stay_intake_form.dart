import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

import '../models/pet_stay_intake.dart';
import '../services/r2_storage_service.dart';
import 'glass_toast.dart';
import 'ngam_network_image.dart';
import 'ngam_switch.dart';

/// Structured species-adaptive animal intake form for all Pet Hotel stays
/// (cats, dogs, rabbits, birds, small pets, reptiles, and other pets).
/// Adapts dynamically per species (e.g. hides mammal-only neutering/core-vaccine
/// prompts for birds, reptiles & small pets, while surfacing habitat/cage options
/// and pet size tiers where relevant) and uses standardized [NgamSwitchTile]s.
class PetStayIntakeForm extends StatefulWidget {
  final List<PetProfileEntry> pets;
  final int maxPets;
  final TextEditingController emergencyPhoneCtrl;
  final TextEditingController preferredVetCtrl;
  final bool policyAgreed;
  final ValueChanged<bool> onPolicyAgreedChanged;
  final VoidCallback onChanged;
  final Map<String, dynamic>? petPolicies;
  final List<String>? roomAcceptedSpecies;
  final Color accentColor;
  final bool isDark;

  const PetStayIntakeForm({
    super.key,
    required this.pets,
    required this.maxPets,
    required this.emergencyPhoneCtrl,
    required this.preferredVetCtrl,
    required this.policyAgreed,
    required this.onPolicyAgreedChanged,
    required this.onChanged,
    this.petPolicies,
    this.roomAcceptedSpecies,
    this.accentColor = const Color(0xFFF59E0B),
    required this.isDark,
  });

  @override
  State<PetStayIntakeForm> createState() => _PetStayIntakeFormState();
}

class _PetStayIntakeFormState extends State<PetStayIntakeForm> {
  final Set<int> _uploadingVaccineIdx = <int>{};
  final ImagePicker _picker = ImagePicker();

  List<String> get _allowedSpecies {
    if (widget.roomAcceptedSpecies != null &&
        widget.roomAcceptedSpecies!.isNotEmpty) {
      final list = widget.roomAcceptedSpecies!
          .map((e) => e.trim().toLowerCase())
          .where((e) => PetProfileEntry.speciesOptions.contains(e))
          .toList();
      if (list.isNotEmpty) return list;
    }
    final raw = widget.petPolicies?['accepted_species'];
    if (raw is List && raw.isNotEmpty) {
      final list = raw
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => PetProfileEntry.speciesOptions.contains(e))
          .toList();
      if (list.isNotEmpty) return list;
    }
    return PetProfileEntry.speciesOptions;
  }

  Future<void> _pickAndUploadVaccineCard(int petIndex) async {
    if (_uploadingVaccineIdx.contains(petIndex)) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
      );
      if (picked == null || !mounted) return;
      setState(() => _uploadingVaccineIdx.add(petIndex));
      final bytes = await picked.readAsBytes();
      final lower = picked.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      final url = await R2StorageService().uploadMedia(
        bytes: bytes,
        fileName: picked.name.isNotEmpty ? picked.name : 'vaccine_card.jpg',
        folder: 'pet_vaccines',
        mimeType: mime,
      );
      if (!mounted) return;
      widget.pets[petIndex].vaccineCardUrl = url;
      widget.onChanged();
      setState(() => _uploadingVaccineIdx.remove(petIndex));
      showGlassToast(context, 'pet_stay.vaccine_card_uploaded'.tr());
    } catch (_) {
      if (!mounted) return;
      setState(() => _uploadingVaccineIdx.remove(petIndex));
      showGlassToast(
        context,
        'pet_stay.err_vaccine_upload_failed'.tr(),
        isError: true,
      );
    }
  }

  Widget _glassCard({required Widget child, EdgeInsets? padding}) {
    final isDark = widget.isDark;
    return Container(
      padding: padding ?? const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.055)
            : Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.11)
              : Colors.black.withValues(alpha: 0.08),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _fieldLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: widget.isDark ? Colors.white70 : const Color(0xFF334155),
        ),
      ),
    );
  }

  InputDecoration _inputDeco(String hint, {List<List<dynamic>>? icon}) {
    final isDark = widget.isDark;
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: 12.5,
        color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
      ),
      prefixIcon: icon != null
          ? Padding(
              padding: const EdgeInsets.all(11),
              child: HugeIcon(
                icon: icon,
                size: 16,
                color: widget.accentColor,
              ),
            )
          : null,
      filled: true,
      fillColor: isDark
          ? Colors.white.withValues(alpha: 0.05)
          : Colors.black.withValues(alpha: 0.03),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: isDark ? Colors.white12 : Colors.black12,
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(
          color: isDark ? Colors.white12 : Colors.black12,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: widget.accentColor, width: 1.4),
      ),
    );
  }

  Widget _choicePill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color? activeColor,
  }) {
    final isDark = widget.isDark;
    final color = activeColor ?? widget.accentColor;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: isDark ? 0.22 : 0.14)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.05)
                  : Colors.black.withValues(alpha: 0.035)),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? color
                : (isDark ? Colors.white12 : Colors.black12),
            width: selected ? 1.2 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected
                ? (isDark ? Colors.white : color)
                : (isDark ? Colors.white70 : const Color(0xFF475569)),
          ),
        ),
      ),
    );
  }

  Widget _buildPetCard(int index, PetProfileEntry pet) {
    final isDark = widget.isDark;
    final accent = widget.accentColor;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final quickBreeds = PetProfileEntry.quickBreedsForSpecies(pet.species);
    final isUploading = _uploadingVaccineIdx.contains(index);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: _glassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: isDark ? 0.20 : 0.13),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedSparkles,
                    size: 16,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'pet_stay.pet_card_title'.tr(args: ['${index + 1}']),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: textPrimary,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    'pet_stay.mandatory_badge'.tr(),
                    style: const TextStyle(
                      color: Color(0xFFEF4444),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                if (widget.pets.length > 1) ...[
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'pet_stay.remove_pet_tooltip'.tr(),
                    constraints: const BoxConstraints(),
                    padding: const EdgeInsets.all(4),
                    onPressed: () {
                      widget.pets.removeAt(index);
                      widget.onChanged();
                      setState(() {});
                    },
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedDelete02,
                      color: Color(0xFFEF4444),
                      size: 17,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),

            // 1. Species (Jenis Haiwan)
            _fieldLabel('pet_stay.species_label'.tr()),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: _allowedSpecies.map((sp) {
                return _choicePill(
                  label: 'pet_stay.species_$sp'.tr(),
                  selected: pet.species == sp,
                  onTap: () {
                    setState(() {
                      if (pet.species != sp) {
                        pet.species = sp;
                        if (!pet.supportsNeutered) pet.neutered = null;
                        if (!pet.isMammalWithVaccine) {
                          pet.vaccinationStatus = '';
                        }
                        if (!pet.supportsPetSize) pet.petSize = '';
                        if (!pet.supportsOwnHabitat) {
                          pet.housingPreference = 'hotel_enclosure';
                        }
                      }
                    });
                    widget.onChanged();
                  },
                );
              }).toList(),
            ),
            if (pet.species == 'other') ...[
              const SizedBox(height: 8),
              TextFormField(
                key: ValueKey('pet_${index}_species_other'),
                initialValue: pet.speciesOther,
                style: TextStyle(color: textPrimary, fontSize: 13),
                decoration: _inputDeco('pet_stay.species_other_hint'.tr()),
                onChanged: (v) {
                  pet.speciesOther = v;
                  widget.onChanged();
                },
              ),
            ],
            const SizedBox(height: 12),

            // 2. Pet Name
            _fieldLabel('pet_stay.name_label'.tr()),
            TextFormField(
              key: ValueKey('pet_${index}_name_${widget.pets.length}'),
              initialValue: pet.name,
              style: TextStyle(color: textPrimary, fontSize: 13.5),
              decoration: _inputDeco(
                'pet_stay.name_hint'.tr(),
                icon: HugeIcons.strokeRoundedTag01,
              ),
              onChanged: (v) {
                pet.name = v;
                widget.onChanged();
              },
            ),
            const SizedBox(height: 12),

            // 3. Breed / Subtype + Quick pick chips
            _fieldLabel(
              pet.requiresBreed
                  ? 'pet_stay.breed_label'.tr()
                  : 'pet_stay.breed_optional_label'.tr(),
            ),
            TextFormField(
              key: ValueKey('pet_${index}_breed_${pet.breed.hashCode}_${pet.species}'),
              initialValue: pet.breed,
              style: TextStyle(color: textPrimary, fontSize: 13.5),
              decoration: _inputDeco(
                pet.requiresBreed
                    ? 'pet_stay.breed_hint'.tr()
                    : 'pet_stay.breed_subtype_hint'.tr(),
                icon: HugeIcons.strokeRoundedFavourite,
              ),
              onChanged: (v) {
                pet.breed = v;
                widget.onChanged();
              },
            ),
            if (quickBreeds.isNotEmpty) ...[
              const SizedBox(height: 7),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Text(
                      'pet_stay.quick_breeds_hint'.tr(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    ...quickBreeds.map((b) {
                      final active = pet.breed.trim().toLowerCase() == b.toLowerCase();
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GestureDetector(
                          onTap: () {
                            setState(() => pet.breed = b);
                            widget.onChanged();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: active
                                  ? accent.withValues(alpha: 0.22)
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : Colors.black.withValues(alpha: 0.04)),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: active
                                    ? accent
                                    : (isDark ? Colors.white12 : Colors.black12),
                              ),
                            ),
                            child: Text(
                              b,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: active ? accent : textSecondary,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),

            // 3b. Pet Size Tier (for Dogs, Cats, Rabbits, Other)
            if (pet.supportsPetSize) ...[
              _fieldLabel('pet_stay.size_label'.tr()),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: PetProfileEntry.petSizeOptions.map((sz) {
                  return _choicePill(
                    label: 'pet_stay.size_$sz'.tr(),
                    selected: pet.petSize == sz,
                    onTap: () {
                      setState(() => pet.petSize = pet.petSize == sz ? '' : sz);
                      widget.onChanged();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],

            // 4. Gender & Neutered (species-aware: hides Neutered for birds/reptiles/small pets)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel(
                        pet.requiresGender
                            ? 'pet_stay.gender_label'.tr()
                            : 'pet_stay.gender_optional_label'.tr(),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: PetProfileEntry.genderOptions.map((g) {
                          return _choicePill(
                            label: 'pet_stay.gender_$g'.tr(),
                            selected: pet.gender == g,
                            onTap: () {
                              setState(() => pet.gender = g);
                              widget.onChanged();
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                if (pet.supportsNeutered) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _fieldLabel('pet_stay.neutered_label'.tr()),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _choicePill(
                              label: 'pet_stay.neutered_yes'.tr(),
                              selected: pet.neutered == true,
                              activeColor: const Color(0xFF10B981),
                              onTap: () {
                                setState(() => pet.neutered = true);
                                widget.onChanged();
                              },
                            ),
                            _choicePill(
                              label: 'pet_stay.neutered_no'.tr(),
                              selected: pet.neutered == false,
                              onTap: () {
                                setState(() => pet.neutered = false);
                                widget.onChanged();
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),

            // 5. Age & Weight (2 columns)
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('pet_stay.age_label'.tr()),
                      TextFormField(
                        key: ValueKey('pet_${index}_age_${widget.pets.length}'),
                        initialValue: pet.age,
                        style: TextStyle(color: textPrimary, fontSize: 13),
                        decoration: _inputDeco('pet_stay.age_hint'.tr()),
                        onChanged: (v) {
                          pet.age = v;
                          widget.onChanged();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('pet_stay.weight_label'.tr()),
                      TextFormField(
                        key: ValueKey('pet_${index}_weight_${widget.pets.length}'),
                        initialValue: pet.weightKg,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: TextStyle(color: textPrimary, fontSize: 13),
                        decoration: _inputDeco('pet_stay.weight_hint'.tr()),
                        onChanged: (v) {
                          pet.weightKg = v;
                          widget.onChanged();
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 5b. Habitat / Own Cage Preference (for Rabbits, Birds, Small Pets, Reptiles)
            if (pet.supportsOwnHabitat) ...[
              _fieldLabel('pet_stay.housing_label'.tr()),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: PetProfileEntry.housingOptions.map((h) {
                  return _choicePill(
                    label: 'pet_stay.housing_$h'.tr(),
                    selected: pet.housingPreference == h,
                    activeColor: const Color(0xFF0EA5E9),
                    onTap: () {
                      setState(() => pet.housingPreference = h);
                      widget.onChanged();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],

            // 6. Vaccination Status + Vaccine Card Upload (Cats & Dogs only)
            if (pet.isMammalWithVaccine) ...[
              _fieldLabel('pet_stay.vaccine_label'.tr()),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: PetProfileEntry.vaccinationOptions.map((v) {
                  final vColor = v == 'up_to_date'
                      ? const Color(0xFF10B981)
                      : (v == 'incomplete' ? accent : const Color(0xFFEF4444));
                  return _choicePill(
                    label: 'pet_stay.vaccine_$v'.tr(),
                    selected: pet.vaccinationStatus == v,
                    activeColor: vColor,
                    onTap: () {
                      setState(() => pet.vaccinationStatus = v);
                      widget.onChanged();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (pet.vaccineCardUrl.isNotEmpty) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: NgamNetworkImage(
                          imageUrl: pet.vaccineCardUrl,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: isUploading
                          ? null
                          : () => _pickAndUploadVaccineCard(index),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        side: BorderSide(color: accent.withValues(alpha: 0.45)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: isUploading
                          ? SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: accent,
                              ),
                            )
                          : HugeIcon(
                              icon: HugeIcons.strokeRoundedImageUpload,
                              size: 16,
                              color: accent,
                            ),
                      label: Text(
                        isUploading
                            ? 'pet_stay.vaccine_card_uploading'.tr()
                            : (pet.vaccineCardUrl.isNotEmpty
                                ? 'pet_stay.vaccine_card_uploaded'.tr()
                                : 'pet_stay.vaccine_card_upload'.tr()),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],

            // 7. Mandatory Healthy & Parasite-Free Declaration (Standardized NgamSwitchTile)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: pet.fleaFreeConfirmed
                    ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.08)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : Colors.black.withValues(alpha: 0.03)),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: pet.fleaFreeConfirmed
                      ? const Color(0xFF10B981).withValues(alpha: 0.5)
                      : (isDark ? Colors.white12 : Colors.black12),
                ),
              ),
              child: NgamSwitchTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                activeColor: const Color(0xFF10B981),
                title: 'pet_stay.flea_free_title'.tr(),
                subtitle: 'pet_stay.flea_free_sub'.tr(),
                value: pet.fleaFreeConfirmed,
                onChanged: (v) {
                  setState(() => pet.fleaFreeConfirmed = v);
                  widget.onChanged();
                },
              ),
            ),
            const SizedBox(height: 12),

            // 8. Diet & Feeding Routine
            _fieldLabel('pet_stay.diet_label'.tr()),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: PetProfileEntry.dietOptions.map((d) {
                return _choicePill(
                  label: 'pet_stay.diet_$d'.tr(),
                  selected: pet.dietType == d,
                  onTap: () {
                    setState(() => pet.dietType = d);
                    widget.onChanged();
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('pet_${index}_feeding_${widget.pets.length}'),
              initialValue: pet.feedingSchedule,
              maxLines: 2,
              minLines: 1,
              style: TextStyle(color: textPrimary, fontSize: 13),
              decoration: _inputDeco(
                'pet_stay.feeding_schedule_hint'.tr(),
                icon: HugeIcons.strokeRoundedRestaurant01,
              ),
              onChanged: (v) {
                pet.feedingSchedule = v;
                widget.onChanged();
              },
            ),
            const SizedBox(height: 12),

            // 9. Temperament
            _fieldLabel('pet_stay.temperament_label'.tr()),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: PetProfileEntry.temperamentOptions.map((t) {
                final active = pet.temperaments.contains(t);
                return _choicePill(
                  label: 'pet_stay.temp_$t'.tr(),
                  selected: active,
                  onTap: () {
                    setState(() {
                      if (active) {
                        pet.temperaments.remove(t);
                      } else {
                        pet.temperaments.add(t);
                      }
                    });
                    widget.onChanged();
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),

            // 10. Optional Microchip / Tag ID
            _fieldLabel('pet_stay.microchip_label'.tr()),
            TextFormField(
              key: ValueKey('pet_${index}_microchip_${widget.pets.length}'),
              initialValue: pet.microchipOrTag,
              style: TextStyle(color: textPrimary, fontSize: 13),
              decoration: _inputDeco(
                'pet_stay.microchip_hint'.tr(),
                icon: HugeIcons.strokeRoundedQrCode,
              ),
              onChanged: (v) {
                pet.microchipOrTag = v;
                widget.onChanged();
              },
            ),
            const SizedBox(height: 12),

            // 11. Medical / Allergies / Medications
            _fieldLabel('pet_stay.medical_label'.tr()),
            TextFormField(
              key: ValueKey('pet_${index}_medical_${widget.pets.length}'),
              initialValue: pet.medicalNotes,
              maxLines: 2,
              minLines: 1,
              style: TextStyle(color: textPrimary, fontSize: 13),
              decoration: _inputDeco(
                'pet_stay.medical_hint'.tr(),
                icon: HugeIcons.strokeRoundedFirstAidKit,
              ),
              onChanged: (v) {
                pet.medicalNotes = v;
                widget.onChanged();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final accent = widget.accentColor;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Header
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.20 : 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedShield01,
                size: 18,
                color: accent,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'pet_stay.intake_title'.tr(),
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'pet_stay.intake_subtitle'.tr(),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Pet Profile Cards (1..N)
        for (int i = 0; i < widget.pets.length; i++)
          _buildPetCard(i, widget.pets[i]),

        if (widget.pets.length < widget.maxPets) ...[
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  widget.pets.add(
                    PetProfileEntry(
                      species: _allowedSpecies.first,
                    ),
                  );
                });
                widget.onChanged();
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: accent,
                side: BorderSide(color: accent.withValues(alpha: 0.45)),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedAdd01,
                size: 16,
                color: accent,
              ),
              label: Text(
                'pet_stay.add_pet_btn'.tr(),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Emergency Contact & Vet Card
        _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedCall02,
                    size: 16,
                    color: accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'pet_stay.emergency_section_title'.tr(),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _fieldLabel('pet_stay.emergency_phone_label'.tr()),
              TextField(
                controller: widget.emergencyPhoneCtrl,
                keyboardType: TextInputType.phone,
                style: TextStyle(color: textPrimary, fontSize: 13.5),
                decoration: _inputDeco(
                  'pet_stay.emergency_phone_hint'.tr(),
                  icon: HugeIcons.strokeRoundedCall02,
                ),
                onChanged: (_) => widget.onChanged(),
              ),
              const SizedBox(height: 10),
              _fieldLabel('pet_stay.preferred_vet_label'.tr()),
              TextField(
                controller: widget.preferredVetCtrl,
                style: TextStyle(color: textPrimary, fontSize: 13.5),
                decoration: _inputDeco(
                  'pet_stay.preferred_vet_hint'.tr(),
                  icon: HugeIcons.strokeRoundedHospital02,
                ),
                onChanged: (_) => widget.onChanged(),
              ),
              const SizedBox(height: 12),

              // Mandatory Pet Boarding Policy Declaration (Standardized NgamSwitchTile)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: widget.policyAgreed
                      ? accent.withValues(alpha: isDark ? 0.16 : 0.10)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.04)
                          : Colors.black.withValues(alpha: 0.03)),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: widget.policyAgreed
                        ? accent.withValues(alpha: 0.55)
                        : (isDark ? Colors.white12 : Colors.black12),
                  ),
                ),
                child: NgamSwitchTile(
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  activeColor: accent,
                  title: 'pet_stay.policy_agree_title'.tr(),
                  subtitle: 'pet_stay.policy_agree_sub'.tr(),
                  value: widget.policyAgreed,
                  onChanged: widget.onPolicyAgreedChanged,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
