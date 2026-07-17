import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/app_design.dart';
import '../core/providers/vapi_call_provider.dart';

class VapiCallScreen extends StatefulWidget {
  final String patientPhone;
  final String patientName;

  const VapiCallScreen({
    super.key,
    required this.patientPhone,
    required this.patientName,
  });

  @override
  State<VapiCallScreen> createState() => _VapiCallScreenState();
}

class _VapiCallScreenState extends State<VapiCallScreen> {
  Timer? _timer;
  int _elapsedSeconds = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<VapiCallProvider>().startCall(
            patientPhone: widget.patientPhone,
            patientName: widget.patientName,
          );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    _elapsedSeconds = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsedSeconds++);
    });
  }

  void _stopTimer() {
    _timer?.cancel();
  }

  String _formatDuration(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Color _statusColor(VapiCallState state) {
    switch (state) {
      case VapiCallState.initiating:
        return AppColors.yellow;
      case VapiCallState.active:
        return AppColors.green;
      case VapiCallState.ended:
        return AppColors.textLight;
      case VapiCallState.error:
        return AppColors.red;
      case VapiCallState.idle:
        return AppColors.textHint;
    }
  }

  String _statusText(VapiCallState state) {
    switch (state) {
      case VapiCallState.initiating:
        return 'Connecting...';
      case VapiCallState.active:
        return 'AI Call Active';
      case VapiCallState.ended:
        return 'Call Ended';
      case VapiCallState.error:
        return 'Call Failed';
      case VapiCallState.idle:
        return 'Preparing...';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<VapiCallProvider>(
      builder: (context, provider, _) {
        // Start/stop timer based on state
        if (provider.state == VapiCallState.active && !_timer!.isActive) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _startTimer());
        } else if (provider.state != VapiCallState.active && _timer!.isActive) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _stopTimer());
        }

        return Scaffold(
          backgroundColor: AppColors.callDarkBg,
          body: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 16),
                // Close button
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () {
                      provider.reset();
                      Navigator.pop(context);
                    },
                  ),
                ),
                const Spacer(flex: 2),
                // Status indicator
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: _statusColor(provider.state),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: _statusColor(provider.state).withOpacity(0.5),
                        blurRadius: 12,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                // Patient name
                Text(
                  widget.patientName,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                // Phone number
                Text(
                  widget.patientPhone,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 16),
                // Status text
                Text(
                  _statusText(provider.state),
                  style: TextStyle(
                    fontSize: 16,
                    color: _statusColor(provider.state),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                // Duration
                if (provider.state == VapiCallState.active)
                  Text(
                    _formatDuration(_elapsedSeconds),
                    style: const TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w300,
                      color: Colors.white,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                const Spacer(flex: 3),
                // Error message
                if (provider.state == VapiCallState.error && provider.errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      provider.errorMessage!,
                      style: const TextStyle(color: AppColors.redLight, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                  ),
                const SizedBox(height: 24),
                // Call ended summary card
                if (provider.state == VapiCallState.ended)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 32),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Column(
                      children: [
                        Icon(Icons.check_circle, color: AppColors.green, size: 32),
                        SizedBox(height: 8),
                        Text(
                          'AI consultation complete',
                          style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Summary saved to patient timeline',
                          style: TextStyle(color: Colors.white60, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 32),
                // End call / Done button
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 48),
                  child: SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton(
                      onPressed: () {
                        if (provider.state == VapiCallState.error || provider.state == VapiCallState.ended) {
                          provider.reset();
                          Navigator.pop(context);
                        } else {
                          provider.endCall();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: provider.state == VapiCallState.active
                            ? AppColors.red
                            : (provider.state == VapiCallState.initiating
                                ? AppColors.textLight
                                : AppColors.primary),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            provider.state == VapiCallState.active
                                ? Icons.call_end
                                : (provider.state == VapiCallState.error || provider.state == VapiCallState.ended
                                    ? Icons.close
                                    : Icons.phone),
                            color: Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            provider.state == VapiCallState.active
                                ? 'End AI Call'
                                : (provider.state == VapiCallState.error || provider.state == VapiCallState.ended
                                    ? 'Done'
                                    : 'Cancel'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 48),
              ],
            ),
          ),
        );
      },
    );
  }
}
