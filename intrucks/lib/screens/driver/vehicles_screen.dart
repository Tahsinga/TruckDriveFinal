import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../core/truck_types.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import 'add_vehicle_screen.dart';
import '../../widgets/map_truck.dart';

class VehiclesScreen extends StatefulWidget {
  const VehiclesScreen({super.key});

  @override
  State<VehiclesScreen> createState() => _VehiclesScreenState();
}

class _VehiclesScreenState extends State<VehiclesScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => context.read<MarketProvider>().fetchVehicles(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final market = context.watch<MarketProvider>();
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 120.0,
            floating: false,
            pinned: true,
            backgroundColor: AppTheme.darkBg,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
            flexibleSpace: FlexibleSpaceBar(
              title: const Text(
                'My Fleet',
                style: TextStyle(fontFamily: 'Figtree', color: Colors.white, fontWeight: FontWeight.w800),
              ),
              background: Container(
                decoration: AppTheme.photoHeader('login'),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(
                    '${market.vehicles.length} Active Vehicles',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.secondaryText(context),
                    ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  TextButton.icon(
                    onPressed: () => market.fetchVehicles(),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Refresh'),
                    style: TextButton.styleFrom(foregroundColor: AppTheme.lime),
                  ),
                ],
              ),
            ),
          ),
          if (market.loading && market.vehicles.isEmpty)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator(color: AppTheme.lime)),
            )
          else if (market.vehicles.isEmpty)
            SliverFillRemaining(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppTheme.surface(context),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: AppTheme.isDark(context) ? 0.2 : 0.05),
                          blurRadius: 20,
                        )
                      ],
                    ),
                    child: AppIcon(Icons.local_shipping_outlined, size: 64, color: AppTheme.secondaryText(context)),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Your fleet is empty',
                    style: TextStyle(
                      color: AppTheme.primaryText(context),
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Add your trucks to start bidding on loads.',
                    style: TextStyle(color: AppTheme.secondaryText(context)),
                  ),
                ],
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _VehicleCard(v: market.vehicles[index]),
                  ),
                  childCount: market.vehicles.length,
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.lime,
        foregroundColor: AppTheme.ink,
        elevation: 4,
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AddVehicleScreen()),
        ),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add New Truck', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
    );
  }
}

class _VehicleCard extends StatelessWidget {
  final Vehicle v;
  const _VehicleCard({required this.v});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: AppTheme.isDark(context) ? 0.18 : 0.04),
            blurRadius: 15,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (v.image != null && v.image!.isNotEmpty)
              Image.network(
                v.image!,
                height: 160,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  height: 160,
                  color: AppTheme.background(context),
                  child: Icon(Icons.broken_image_outlined, color: AppTheme.secondaryText(context)),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceHigh(context),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const AppIcon(Icons.local_shipping_rounded, color: AppTheme.lime),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${v.make} ${v.model}',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Flexible(child: Text(
                              v.plateNumber,
                              style: const TextStyle(
                                color: AppTheme.lime,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.5,
                              ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 8),
                            Text('•', style: TextStyle(color: AppTheme.secondaryText(context))),
                            const SizedBox(width: 8),
                            Flexible(child: Text(
                              '${v.capacityTonnes}t · ${truckTypeLabel(v.truckType)}',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.secondaryText(context),
                                fontWeight: FontWeight.w500,
                              ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () {}, // Edit action
                    icon: Icon(Icons.more_vert_rounded, color: AppTheme.secondaryText(context)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
