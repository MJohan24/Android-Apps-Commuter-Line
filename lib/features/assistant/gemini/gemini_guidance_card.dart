import 'package:flutter/material.dart';
import 'gemini_localizations.dart';
import '../../../core/theme/app_colors.dart';

/// Uses the host app's card, typography and palette; telemetry stays expandable.
class GeminiGuidanceCard extends StatelessWidget {
  const GeminiGuidanceCard({
    super.key,
    required this.status,
    required this.proposal,
    required this.trace,
  });
  final String status;
  final Map<String, Object?>? proposal;
  final Map<String, Object?> trace;

  String instruction(BuildContext context) => switch (proposal?['command']) {
    'forward' => geminiCopy(context).geminiForward,
    'turnLeft' || 'turnRight' => geminiCopy(
      context,
    ).geminiTurn('${proposal?['clock_direction']}'),
    'adjust' => geminiCopy(
      context,
    ).geminiAdjust('${proposal?['clock_direction']}'),
    'awaitingChoice' => geminiCopy(context).geminiJunction,
    'stop' => geminiCopy(context).geminiStop,
    _ => geminiCopy(context).geminiWaiting,
  };

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.volume_up_outlined, color: AppColors.primaryPurple),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  geminiCopy(context).cameraGuideTitle,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            instruction(context),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(status, style: const TextStyle(color: AppColors.textSecondary)),
        ],
      ),
    ),
  );
}
