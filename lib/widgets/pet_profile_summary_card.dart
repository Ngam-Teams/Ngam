import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../models/pet_stay_intake.dart';
import 'ngam_network_image.dart';

/// Reusable Pet Boarding Profile summary card rendered in:
///  - Checkout Review (`bookings_view.dart`)
///  - Customer Booking Ticket (`booking_ticket_screen.dart`)
///  - Public Shareable Ticket (`public_booking_ticket_screen.dart`, with
///    `hidePrivateContact: true` so emergency phone numbers stay private).
class PetProfileSummaryCard extends StatelessWidget {
  final List<PetProfileEntry> pets;
  final String? emergencyPhone;
  final String? preferredVet;
  final bool isDark;
  final bool hidePrivateContact;

  const PetProfileSummaryCard({
    super.key,
    required this.pets,
    this.emergencyPhone,
    this.preferredVet,
    required this.isDark,
    this.hidePrivateContact = false,
  });

  static List<PetProfileEntry> parseFromMetadata(Map<String, dynamic> meta) {
    final raw = meta['pet_profiles'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => PetProfileEntry.fromJson(Map<String, dynamic>.from(m)))
        .where((p) => p.name.isNotEmpty || p.breed.isNotEmpty)
        .toList();
  }

  void _openImagePreview(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black87,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            InteractiveViewer(
              child: NgamNetworkImage(
                imageUrl: url,
                fit: BoxFit.contain,
                cacheWidth: 1080,
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedCancel01,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (pets.isEmpty) return const SizedBox.shrink();
    const accent = Color(0xFFF59E0B);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF475569);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.10 : 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const HugeIcon(
                icon: HugeIcons.strokeRoundedSparkles,
                color: accent,
                size: 16,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'pet_stay.summary_card_title'.tr(),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'stay_booking_extra.pets_short'.tr(args: ['${pets.length}']),
                  style: const TextStyle(
                    color: accent,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < pets.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Divider(
                  height: 1,
                  color: accent.withValues(alpha: 0.20),
                ),
              ),
            _buildPetItem(context, pets[i], textPrimary, textSecondary, accent),
          ],
          if (!hidePrivateContact &&
              ((emergencyPhone ?? '').trim().isNotEmpty ||
                  (preferredVet ?? '').trim().isNotEmpty)) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: accent.withValues(alpha: 0.20)),
            ),
            if ((emergencyPhone ?? '').trim().isNotEmpty)
              _metaLine(
                HugeIcons.strokeRoundedCall02,
                '${'pet_stay.summary_emergency_contact'.tr()}: ${emergencyPhone!.trim()}',
                textSecondary,
              ),
            if ((preferredVet ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              _metaLine(
                HugeIcons.strokeRoundedHospital02,
                '${'pet_stay.summary_preferred_vet'.tr()}: ${preferredVet!.trim()}',
                textSecondary,
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildPetItem(
    BuildContext context,
    PetProfileEntry p,
    Color textPrimary,
    Color textSecondary,
    Color accent,
  ) {
    final isVaccOk = p.vaccinationStatus == 'up_to_date';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${p.name} • ${p.displaySpecies}${p.breed.isNotEmpty ? ' (${p.breed})' : ''}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: textPrimary,
                ),
              ),
            ),
            if (p.vaccineCardUrl.isNotEmpty && !hidePrivateContact)
              GestureDetector(
                onTap: () => _openImagePreview(context, p.vaccineCardUrl),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'pet_stay.vaccine_card_view'.tr(),
                    style: const TextStyle(
                      color: Color(0xFF10B981),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            if (p.displaySize.isNotEmpty)
              _pill(p.displaySize, const Color(0xFF6366F1)),
            if (p.displayGender.isNotEmpty) _pill(p.displayGender, accent),
            if (p.displayNeutered.isNotEmpty)
              _pill(p.displayNeutered, const Color(0xFF38BDF8)),
            if (p.age.isNotEmpty) _pill(p.age, const Color(0xFFA78BFA)),
            if (p.weightKg.isNotEmpty)
              _pill('${p.weightKg} kg', const Color(0xFF60A5FA)),
            if (p.displayVaccination.isNotEmpty)
              _pill(
                p.displayVaccination,
                isVaccOk ? const Color(0xFF10B981) : const Color(0xFFEF4444),
              ),
            if (p.fleaFreeConfirmed)
              _pill('pet_stay.summary_flea_free_ok'.tr(), const Color(0xFF10B981)),
            if (p.housingPreference == 'bring_own_cage')
              _pill(p.displayHousing, const Color(0xFF0EA5E9)),
            if (p.displayDiet.isNotEmpty) _pill(p.displayDiet, accent),
            for (final t in p.temperaments)
              _pill('pet_stay.temp_$t'.tr(), const Color(0xFFEC4899)),
          ],
        ),
        if (p.microchipOrTag.isNotEmpty && !hidePrivateContact) ...[
          const SizedBox(height: 6),
          _metaLine(
            HugeIcons.strokeRoundedQrCode,
            '${'pet_stay.microchip_label'.tr()}: ${p.microchipOrTag}',
            textSecondary,
          ),
        ],
        if (p.feedingSchedule.isNotEmpty) ...[
          const SizedBox(height: 6),
          _metaLine(
            HugeIcons.strokeRoundedRestaurant01,
            '${'pet_stay.feeding_schedule_label'.tr()}: ${p.feedingSchedule}',
            textSecondary,
          ),
        ],
        if (p.medicalNotes.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFEF4444).withValues(alpha: isDark ? 0.14 : 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFFEF4444).withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedFirstAidKit,
                  size: 14,
                  color: Color(0xFFEF4444),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${'pet_stay.summary_medical_alert'.tr()}: ${p.medicalNotes}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white.withValues(alpha: 0.92) : color,
        ),
      ),
    );
  }

  Widget _metaLine(List<List<dynamic>> icon, String text, Color color) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: HugeIcon(icon: icon, size: 13.5, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 11.5, color: color, height: 1.35),
          ),
        ),
      ],
    );
  }
}
