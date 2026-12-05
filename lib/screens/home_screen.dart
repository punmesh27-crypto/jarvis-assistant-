import 'dart:async';
import '../services/voice_service.dart';
import '../services/jarvis_command_service.dart';
import '../services/three_d_service.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/jarvis_orb.dart';
import '../widgets/hologram_interface.dart';
import '../widgets/jarvis_3d_hologram.dart';
import 'chat_screen.dart';
import 'camera_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  String selectedAI = "Auto Mode";
  final VoiceService _voiceService = VoiceService();
  final JarvisCommandService _commandService = JarvisCommandService();
  final ThreeDService _threeDService = ThreeDService();
  bool _isGenerating3D = false;
  bool _isListening = false;
  bool _isStartingVoice = false;
  bool _commandHandled = false;
  bool _wakeModeEnabled = true;
  Timer? _wakeRetryTimer;
  String _modelUrl = "https://storage.googleapis.com/three-ws-avatar-reconstructions/raw-meshes/trellis/6b79132c-95fc-42b0-8c87-3f220f1cab8a.glb";


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startVoiceCommand();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_wakeModeEnabled && mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _startVoiceCommand();
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(_voiceService.stopListening());
      if (mounted) setState(() => _isListening = false);
    }
  }

  void _handleGestureSelection(int index) {
    if (index == 0) {
      showDialog(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text("SELECT AI MODEL"),
          children: ["Auto Mode", "ChatGPT", "Gemini", "Claude"]
              .map((ai) => SimpleDialogOption(
                    onPressed: () {
                      setState(() => selectedAI = ai);
                      Navigator.pop(dialogContext);
                    },
                    child: Text(ai),
                  ))
              .toList(),
        ),
      );
    } else if (index == 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Camera Interaction is active")),
      );
    } else if (index == 2) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => ChatScreen(selectedAI: selectedAI),
        ),
      );
    }
  }

  void _activateWakeMode() {
    _wakeModeEnabled = true;
    _startVoiceCommand();
  }

  void _scheduleWakeRetry(Duration delay) {
    _wakeRetryTimer?.cancel();
    _wakeRetryTimer = Timer(delay, () {
      _wakeRetryTimer = null;
      if (!mounted ||
          !_wakeModeEnabled ||
          _isListening ||
          _isStartingVoice ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      _startVoiceCommand();
    });
  }

  Future<void> _startVoiceCommand({
    bool waitingForWakeWord = true,
  }) async {
    _wakeRetryTimer?.cancel();
    _wakeRetryTimer = null;

    if (!_wakeModeEnabled ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        _isListening ||
        _isStartingVoice) return;

    _isStartingVoice = true;
    _commandHandled = false;

    try {
      await _voiceService.startListening(
        locale: "en-US",
        onResult: (words) async {
          if (!mounted || _commandHandled) return;

          if (waitingForWakeWord) {
            if (!_commandService.isWakeWord(words)) return;

            _commandHandled = true;
            await _voiceService.stopListening();

            if (!mounted) return;
            setState(() => _isListening = false);

            await _voiceService.speak("Yes?", locale: "en-US");

            if (mounted) {
              await _startVoiceCommand(waitingForWakeWord: false);
            }
            return;
          }

          final command = _commandService.parseCommand(words);
          if (command == null) return;

          _commandHandled = true;
          await _voiceService.stopListening();

          if (!mounted) return;
          setState(() => _isListening = false);

          _commandService.debugCommand(command);

          if (command == "start_hand_interaction") {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CameraScreen(onSelect: _handleGestureSelection),
              ),
            );
          } else if (command == "go_to_chat") {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ChatScreen(selectedAI: selectedAI),
              ),
            );
          } else if (command == "generate_3d_model") {
            await _show3DModelDialog();
          } else if (command == "sleep_mode") {

            _wakeModeEnabled = false;

            await _voiceService.stopListening();
          }

          if (command != "sleep_mode" && mounted) {
            await _startVoiceCommand();
          }
        },
        onListeningChanged: (listening) {
          if (mounted) {
            setState(() => _isListening = listening);
          }
        },
        onError: (message) {
          if (!mounted) return;
          setState(() => _isListening = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Voice error: $message")),
          );
          _scheduleWakeRetry(const Duration(seconds: 1));
        },
        onStatusChanged: (status) {
          final normalizedStatus = status.toLowerCase();
          if (normalizedStatus != "done" && normalizedStatus != "notlistening") return;
          _scheduleWakeRetry(const Duration(milliseconds: 700));
        },
      );
    } catch (error) {
      if (mounted) {
        setState(() => _isListening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Voice error: $error")),
        );
      }
    } finally {
      _isStartingVoice = false;
    }
  }
  Future<void> _show3DModelDialog() async {
    final promptController = TextEditingController();

    final prompt = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text("GENERATE 3D MODEL"),
          content: TextField(
            controller: promptController,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: "Describe your 3D model...",
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text("CANCEL"),
            ),
            ElevatedButton(
              onPressed: () {
                final prompt = promptController.text.trim();
                if (prompt.isEmpty) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(
                      content: Text("Enter a model description."),
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext, prompt);
              },
              child: const Text("PREPARE REQUEST"),
            ),
          ],
        );
      },
    );

    promptController.dispose();
    if (prompt != null && prompt.isNotEmpty && mounted) {
      await _generate3DModel(prompt);
    }
  }

  Future<void> _generate3DModel(String prompt) async {
    if (_isGenerating3D || !mounted) return;

    setState(() => _isGenerating3D = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Generating your 3D model..."),
        duration: Duration(minutes: 5),
      ),
    );

    try {
      final modelUrl = await _threeDService.generateModel(prompt);
      if (!mounted) return;

      setState(() => _modelUrl = modelUrl);
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("3D model generated successfully.")),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("3D generation failed: $error")),
      );
    } finally {
      if (mounted) setState(() => _isGenerating3D = false);
    }
  }

  @override
  void dispose() {
    _wakeRetryTimer?.cancel();
    _wakeRetryTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(
      _voiceService.stopListening().catchError((Object error) {
        debugPrint('Home voice cleanup error: $error');
      }),
    );
    unawaited(
      _voiceService.stopSpeaking().catchError((Object error) {
        debugPrint('Home TTS cleanup error: $error');
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 40),
            const Text(
              'J A R V I S',
              style: TextStyle(
                color: AppTheme.primaryBlue,
                fontSize: 28,
                fontWeight: FontWeight.bold,
                letterSpacing: 8,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'SYSTEM STANDING BY',
              style: TextStyle(
                color: AppTheme.mutedTextColor,
                fontSize: 12,
                letterSpacing: 4,
              ),
            ),
            const Spacer(),
            SizedBox(
              width: 280,
              height: 280,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const HologramInterface(),
                  Positioned.fill(
                    child: Jarvis3DHologram(modelUrl: _modelUrl),
                  ),
                  Center(
                    child: GestureDetector(
                      onTap: _activateWakeMode,
                      child: JarvisOrb(
                        size: 180,
                        isListening: _isListening,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_isGenerating3D) ...[
              const SizedBox(height: 12),
              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppTheme.primaryBlue,
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'GENERATING 3D MODEL...',
                    style: TextStyle(
                      color: AppTheme.primaryBlue,
                      fontSize: 11,
                      letterSpacing: 2,
                    ),
                  ),
                ],
              ),
            ],
            const Spacer(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: DropdownButtonFormField<String>(
                value: selectedAI,
                dropdownColor: AppTheme.panelColor,
                style: const TextStyle(color: AppTheme.primaryBlue),
                decoration: const InputDecoration(
                  labelText: "SELECT AI MODEL",
                  labelStyle: TextStyle(color: AppTheme.mutedTextColor),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: AppTheme.primaryBlue),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: AppTheme.primaryBlue),
                  ),
                ),
                items: ["Auto Mode", "ChatGPT", "Gemini", "Claude"]
                    .map((ai) => DropdownMenuItem(
                          value: ai,
                          child: Text(ai),
                        ))
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => selectedAI = value);
                  }
                },
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 32,
                vertical: 24,
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.panelColor,
                    foregroundColor: AppTheme.primaryBlue,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(
                        color: AppTheme.primaryBlue,
                        width: 1,
                      ),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ChatScreen(selectedAI: selectedAI),
                      ),
                    );
                  },
                  child: const Text(
                    'ENTER CHAT INTERFACE',
                    style: TextStyle(
                      letterSpacing: 2,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
