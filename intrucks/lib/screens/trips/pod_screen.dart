import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../models/models.dart';

class ProofOfDeliveryScreen extends StatelessWidget {
  final Trip trip;
  const ProofOfDeliveryScreen({super.key, required this.trip});

  @override
  Widget build(BuildContext context) {
    final pod = trip.pod;
    
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Proof of Delivery'),
      ),
      body: pod == null 
        ? Center(
            child: Text(
              'No POD available for this trip.',
              style: TextStyle(color: AppTheme.secondaryText(context)),
            ),
          )
        : SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cargo Photo',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.primaryText(context)),
                ),
                const SizedBox(height: 12),
                if (pod.photo != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      pod.photo!,
                      width: double.infinity,
                      height: 250,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        height: 200,
                        color: AppTheme.surfaceHigh(context),
                        child: Icon(Icons.image_not_supported, size: 48, color: AppTheme.secondaryText(context)),
                      ),
                    ),
                  )
                else
                  Text('No photo uploaded', style: TextStyle(color: AppTheme.secondaryText(context))),
                const SizedBox(height: 32),
                Text(
                  'Receiver Signature',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.primaryText(context)),
                ),
                const SizedBox(height: 12),
                if (pod.signature != null)
                  Container(
                    width: double.infinity,
                    height: 150,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.border(context)),
                    ),
                    child: Image.network(
                      pod.signature!,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Center(child: Text('Signature could not be loaded')),
                    ),
                  )
                else
                  Text('No signature provided', style: TextStyle(color: AppTheme.secondaryText(context))),
                const SizedBox(height: 32),
                _infoRow(context, 'Received By', pod.receivedBy),
                const SizedBox(height: 16),
                _infoRow(context, 'Delivered At', pod.createdAt.split('T')[0]), // Simple date format
                const SizedBox(height: 16),
                Text(
                  'Notes',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.primaryText(context)),
                ),
                const SizedBox(height: 8),
                Text(
                  pod.notes.isEmpty ? 'No notes provided' : pod.notes,
                  style: TextStyle(color: AppTheme.secondaryText(context)),
                ),
                const SizedBox(height: 40),
              ],
            ),
          ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.primaryText(context)),
        ),
        const SizedBox(height: 4),
        Text(
          value.isEmpty ? 'Not specified' : value,
          style: TextStyle(fontSize: 18, color: AppTheme.primaryText(context)),
        ),
      ],
    );
  }
}
