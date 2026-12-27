import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../services/device_memory_service.dart';
import '../../services/phone_pairing_service.dart' show PairingKind;
import '../../services/storage_service.dart';
import '../../services/vesper_ai/ai_provider.dart';
import '../../services/vesper_ai/anthropic_provider.dart';
import '../../services/vesper_ai/gemini_provider.dart';
import '../../services/vesper_ai/mcp_bridge.dart';
import '../../services/vesper_ai/openai_provider.dart';
import '../../services/vesper_ai/vesper_ai.dart';
import '../../services/vesper_ai/vesper_tools.dart';
import '../../services/vesper_ai/voice_key.dart';
import '../../utils/time_format.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_menu_tile.dart';
import '../../widgets/tv_switch_list_tile.dart';
import '../../widgets/tv_text_field_gate.dart';
import 'phone_link_screen.dart';

// The pages behind Settings > Vesper AI's rows (settings_catalog.dart).
// Until 2026-12-27 they were one long page behind a row that was also called
// Vesper AI; owner: "It's messy and it's very hard to find how and where to
// connect a MCP connector".

/// Where the pictures and the details are; the app's own steps stay short
/// because Claude and ChatGPT move their menus around.
const vesperAiGuide = 'vespertv.app/vesper-ai';

Widget _note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(text,
          style: const TextStyle(fontSize: 13, color: Colors.white60)),
    );

/// How a row in Settings names the viewer's own AI (null = none).
String? aiProviderName(String? provider) => switch (provider) {
      'anthropic' => 'Claude',
      'gemini' => 'Gemini',
      'openai' => tr('OpenAI-compatible'),
      _ => null,
    };

/// Settings > Vesper AI > Connect an AI app (MCP): Claude, ChatGPT or any
/// MCP app drives VesperTV through the relay ([McpBridge]). Off: one switch.
/// On: the three steps beside the code to scan, and whether an app has used
/// it yet.
class ConnectAiAppScreen extends StatefulWidget {
  const ConnectAiAppScreen({super.key});

  @override
  State<ConnectAiAppScreen> createState() => _ConnectAiAppScreenState();
}

class _ConnectAiAppScreenState extends State<ConnectAiAppScreen> {
  late final StorageService _storage = context.read<StorageService>();
  final _switchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    unawaited(McpBridge.instance.checkRelay());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _switchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _switchFocus.dispose();
    super.dispose();
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Reset the address')),
        content: Text(tr('The old address stops working; add the new one')),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Reset')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await McpBridge.instance.reset();
    if (mounted) setState(() {});
  }

  Future<void> _copy(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('URL copied'))));
  }

  Widget _step(int n, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border:
                    Border.all(color: Theme.of(context).colorScheme.primary),
              ),
              child: Text('$n',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.primary)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ],
        ),
      );

  Widget _steps(String address, {required bool tv}) {
    const small = TextStyle(fontSize: 13, color: Colors.white70, height: 1.4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _step(1, [
          Text(tv
              ? tr(
                  'Scan this code with your phone. The page it opens has your private address and a Copy button.')
              : tr('Copy your private address.')),
          const SizedBox(height: 4),
          SelectableText(address,
              style: const TextStyle(fontSize: 11.5, color: Colors.white54)),
          if (!tv) ...[
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => _copy(address),
              icon: const Icon(Icons.copy, size: 18),
              label: Text(tr('Copy URL')),
            ),
          ],
        ]),
        _step(2, [
          Text(tr('Add it to your AI app as a custom connector (MCP server):')),
          const SizedBox(height: 4),
          Text(tr('Claude: Customize > Connectors > + > Add custom connector'),
              style: small),
          Text(
              tr('ChatGPT: chatgpt.com/plugins on a computer > + > Add custom MCP server (not in every plan)'),
              style: small),
          Text(tr('Another AI app: a Streamable HTTP server at this address'),
              style: small),
        ]),
        _step(3, [
          Text(tr('Ask it something, like "what\'s on TSN 1?"')),
        ]),
      ],
    );
  }

  Widget _status() => ListenableBuilder(
        listenable: Listenable.merge(
            [McpBridge.instance.lastContact, McpBridge.instance.lastApp]),
        builder: (context, _) {
          final reached = McpBridge.instance.lastContact.value != null;
          final used = McpBridge.instance.lastApp.value;
          final (icon, color, text) = !reached
              ? (Icons.sync, Colors.white54, tr('Connecting to the relay...'))
              : used == null
                  ? (
                      Icons.hourglass_empty,
                      Theme.of(context).colorScheme.primary,
                      tr('Ready: waiting for your AI app')
                    )
                  : (
                      Icons.check_circle,
                      Colors.greenAccent,
                      tr('Your AI app is connected. Last request: {time}',
                          {'time': _ago(used)})
                    );
          return Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: TextStyle(color: color))),
            ]),
          );
        },
      );

  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return tr('just now');
    if (d.inMinutes < 60) return tr('{n} min ago', {'n': d.inMinutes});
    return TimeFormat.dateTime(at);
  }

  @override
  Widget build(BuildContext context) {
    final on = _storage.getAiLinkEnabled();
    final address = McpBridge.instance.connectorUrl;
    // A phone or a computer can't scan its own screen: it copies instead.
    final tv = DeviceTypeService.television;
    return SettingsScaffold(
      title: tr('Connect an AI app (MCP)'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvSwitchListTile(
              focusNode: _switchFocus,
              title: Text(tr('Let AI apps control VesperTV')),
              subtitle: Text(tr(
                  'Requests pass through the VesperTV relay to this TV while the app is open. The relay keeps nothing.')),
              value: on,
              onChanged: (v) async {
                await McpBridge.instance.setEnabled(v);
                if (v) unawaited(McpBridge.instance.checkRelay());
                if (mounted) setState(() {});
              },
            ),
            if (!on || address == null)
              _note(tr(
                  'Use VesperTV from the AI app you already have (Claude, ChatGPT or any app with MCP connectors), on your phone or computer, by voice or text, with your own subscription. Plays and changes are confirmed on the TV.'))
            else ...[
              const SizedBox(height: 10),
              _status(),
              LayoutBuilder(builder: (context, box) {
                final steps = _steps(address, tv: tv);
                if (!tv) return steps;
                final code = Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(
                    data: address,
                    size: 168,
                    padding: EdgeInsets.zero,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    backgroundColor: Colors.white,
                  ),
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    code,
                    const SizedBox(width: 18),
                    Expanded(child: steps),
                  ],
                );
              }),
              TvSwitchListTile(
                title: Text(tr('Ask on the TV first')),
                subtitle: Text(tr(
                    'Playing, hiding, changing settings or clearing history from an AI app waits for OK on the TV.')),
                value: _storage.getAiConfirmRemotePlay(),
                onChanged: (v) async {
                  await _storage.setAiConfirmRemotePlay(v);
                  if (mounted) setState(() {});
                },
              ),
              TvMenuTile(
                icon: Icons.restart_alt,
                title: tr('Reset the address'),
                subtitle: tr('The old address stops working; add the new one'),
                onTap: _reset,
              ),
              ValueListenableBuilder<List<String>>(
                valueListenable: McpBridge.instance.activity,
                builder: (context, lines, _) => lines.isEmpty
                    ? const SizedBox.shrink()
                    : _note('${tr('Recent requests')}: ${lines.join(' · ')}'),
              ),
              _note(
                  '${tr('Keep this address private: anyone with it can control VesperTV while it is open.')} '
                  '${tr('Step by step: {url}', {'url': vesperAiGuide})}'),
            ],
          ],
        ),
      ),
    );
  }
}

/// Settings > Vesper AI > Your AI key: Claude, Gemini or an OpenAI-style
/// service answers inside Vesper, with the viewer's own key.
class AiKeyScreen extends StatefulWidget {
  const AiKeyScreen({super.key});

  @override
  State<AiKeyScreen> createState() => _AiKeyScreenState();
}

class _AiKeyScreenState extends State<AiKeyScreen> {
  late final StorageService _storage = context.read<StorageService>();
  late String? _provider = _storage.getAiProvider();

  /// The one in use when the page opened: the remote starts on it.
  late final String? _openedOn = _provider;
  late final _model = TextEditingController(text: _storage.getAiModel() ?? '');
  late final _key = TextEditingController(text: _storage.getAiApiKey() ?? '');
  late final _baseUrl =
      TextEditingController(text: _storage.getAiBaseUrl() ?? '');
  final _modelFocus = FocusNode();
  final _keyFocus = FocusNode();
  final _baseFocus = FocusNode();
  final _saveFocus = FocusNode();
  bool _testing = false;

  @override
  void dispose() {
    for (final n in [_modelFocus, _keyFocus, _baseFocus, _saveFocus]) {
      n.dispose();
    }
    _model.dispose();
    _key.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  String get _defaultModel => switch (_provider) {
        'anthropic' => AnthropicProvider.defaultModel,
        'gemini' => GeminiProvider.defaultModel,
        _ => '',
      };

  Future<void> _save({bool test = true}) async {
    await _storage.setAiConfig(
        provider: _provider,
        model: _model.text,
        apiKey: _key.text,
        baseUrl: _provider == 'openai' ? _baseUrl.text : '');
    if (!mounted) return;
    if (_provider == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Vesper uses its built-in commands only.'))));
      return;
    }
    final provider = AiProvider.fromSettings(
        provider: _provider,
        model: _model.text,
        apiKey: _key.text,
        baseUrl: _baseUrl.text);
    if (provider == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_provider == 'openai'
              ? tr('Saved. Add the model name (and the key for OpenAI).')
              : tr('Saved. Add your key to use it.'))));
      return;
    }
    if (!test) return;
    setState(() => _testing = true);
    String message;
    var ok = false;
    try {
      final words = await provider.send(
          'Say hello to the viewer in a few words.',
          system: VesperAi.systemPrompt(L10n.code),
          tools: const <VesperTool>[],
          runTool: (_, __) async => const {});
      ok = true;
      message = tr('Saved — it answered: {text}', {'text': words});
    } on AiProviderError catch (e) {
      message = e.message;
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() => _testing = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, maxLines: 4, overflow: TextOverflow.ellipsis),
      backgroundColor: ok ? null : Colors.red.shade900,
    ));
  }

  Future<void> _fromPhone() async {
    final key = await PhoneLinkScreen.open(context,
        title: tr('Your AI key'), kind: PairingKind.apiKey);
    if (key == null || !mounted) return;
    _key.text = key;
    _saveFocus.requestFocus();
  }

  Widget _field(
      TextEditingController c, FocusNode focus, FocusNode next, String label,
      {String? hint, bool obscure = false}) {
    return TvTextFieldGate(
      focusNode: focus,
      builder: (context, readOnly) => TextField(
        controller: c,
        focusNode: focus,
        readOnly: readOnly,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => next.requestFocus(),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compatible = _provider == 'openai';
    return SettingsScaffold(
      title: tr('Your AI key'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _note(tr(
                'Bring your own AI key: VesperTV sends what you say and what it finds in your playlists straight to that AI, never through us. You pay the AI service for what you use.')),
            const SizedBox(height: 4),
            // The app's own buttons: a ChoiceChip hardly shows the remote.
            LayoutBuilder(builder: (context, box) {
              final columns = box.maxWidth >= 560 ? 4 : 2;
              final width = (box.maxWidth - 8 * (columns - 1)) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final id in [null, 'anthropic', 'openai', 'gemini'])
                    SizedBox(
                      width: width,
                      child: ModeButton(
                        autofocus: _openedOn == id,
                        label: aiProviderName(id) ?? tr('None'),
                        icon: _provider == id ? Icons.check : null,
                        selected: _provider == id,
                        onTap: () => setState(() => _provider = id),
                      ),
                    ),
                ],
              );
            }),
            if (_provider != null) ...[
              const SizedBox(height: 10),
              _note(switch (_provider) {
                'anthropic' => tr(
                    'Key from console.anthropic.com. Models: {list}.',
                    {'list': AnthropicProvider.suggestedModels.join(', ')}),
                'gemini' => tr('Key from aistudio.google.com.'),
                _ => tr(
                    'OpenAI, or any service with the same API (OpenRouter, Groq, Mistral, a local Ollama or LM Studio): its address, model name and key.'),
              }),
              _field(_key, _keyFocus, _modelFocus, tr('API key'),
                  obscure: true),
              const SizedBox(height: 12),
              _field(_model, _modelFocus, compatible ? _baseFocus : _saveFocus,
                  tr('Model'),
                  hint: _defaultModel.isEmpty
                      ? null
                      : tr('Default: {model}', {'model': _defaultModel})),
              if (compatible) ...[
                const SizedBox(height: 12),
                _field(_baseUrl, _baseFocus, _saveFocus, tr('Address'),
                    hint: OpenAiProvider.defaultBaseUrl),
              ],
            ],
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 8, children: [
              FilledButton(
                focusNode: _saveFocus,
                onPressed: _testing ? null : _save,
                child: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(
                        _provider == null ? tr('Save') : tr('Save and test')),
              ),
              if (_provider != null)
                OutlinedButton.icon(
                  onPressed: _fromPhone,
                  icon: const Icon(Icons.smartphone),
                  label: Text(tr('Key from phone')),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Settings > Vesper AI > Things to ask.
class VesperExamplesScreen extends StatelessWidget {
  const VesperExamplesScreen({super.key});

  /// Each quoted example of a [line] (`"play TSN 1" · "pause"`) on its own.
  Widget _examples(String line) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final example in line.split(' · '))
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: Text(example, style: const TextStyle(fontSize: 13)),
              ),
            ),
        ],
      );

  Widget _title(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
        child: Text(text,
            style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.primary)),
      );

  @override
  Widget build(BuildContext context) => SettingsScaffold(
        title: tr('Things to ask'),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _title(context, tr('Without any AI (remote, typing or phone):')),
              _examples(tr(
                  '"play TSN 1" · "mets RDS" · "pause" · "go back 30 seconds" · "next channel" · "next episode" · "back to live" · "what\'s on" · "what\'s on TSN 1" · "when is the Simpsons on" · "open the movies" · "search for Dune" · "put on the Habs game" · "today\'s games" · "add this to my watch list" · "my favourites" · "help"')),
              _title(context, tr('With your AI, or from Claude / ChatGPT:')),
              _examples(tr(
                  '"make me a movie night list for Friday" (it goes on your watch list on Home) · "hide every Turkish group" · "what crime shows do I have?" · "is the Leafs game on, and on which channel?" · "play the newest episode of something like Severance" · "pause the TV" · "tell the TV dinner is ready"')),
            ],
          ),
        ),
      );
}

/// Settings > Vesper AI > Make Vesper the TV's assistant (Android).
class VesperAssistantScreen extends StatelessWidget {
  const VesperAssistantScreen({super.key});

  @override
  Widget build(BuildContext context) => SettingsScaffold(
        title: tr('Make Vesper the TV\'s assistant (advanced)'),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(
                  'On some Android TV boxes the remote\'s assistant button can open Vesper even outside VesperTV. From a computer with ADB connected to the box, run:')),
              const SizedBox(height: 10),
              const SelectableText(
                  'adb shell settings put secure assistant com.nox.nox_iptv/.MainActivity',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 13)),
              const SizedBox(height: 10),
              Text(
                  tr('To undo it, pick your assistant again in the TV\'s settings (Apps > Default apps > Assistant), or run: adb shell settings delete secure assistant. Google TV and Fire TV may ignore it.'),
                  style: const TextStyle(fontSize: 13, color: Colors.white60)),
            ],
          ),
        ),
      );
}

/// Settings > Vesper AI > Teach it your remote's button: waits for a press
/// and keeps it as the voice button (turned on with it). Arrows, OK and Back
/// keep their normal job, so Cancel and Forget stay reachable.
Future<void> showLearnVoiceButton(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const _LearnVoiceButtonDialog(),
    );

class _LearnVoiceButtonDialog extends StatefulWidget {
  const _LearnVoiceButtonDialog();

  @override
  State<_LearnVoiceButtonDialog> createState() =>
      _LearnVoiceButtonDialogState();
}

class _LearnVoiceButtonDialogState extends State<_LearnVoiceButtonDialog> {
  late final StorageService _storage = context.read<StorageService>();

  @override
  void initState() {
    super.initState();
    VoiceKey.learning = _onKey;
  }

  @override
  void dispose() {
    if (VoiceKey.learning == _onKey) VoiceKey.learning = null;
    super.dispose();
  }

  bool _onKey(KeyDownEvent event) {
    if (!mounted || VoiceKey.isNavigation(event)) return false;
    final key = event.logicalKey.keyId;
    unawaited(_storage.setAiLearnedKey(key));
    unawaited(_storage.setAiVoiceButton(true));
    _close(tr('Learned: {key}', {'key': VoiceKey.describe(key)}));
    return true;
  }

  void _close([String? message]) {
    VoiceKey.learning = null;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    if (message != null) {
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final learned = _storage.getAiLearnedKey();
    return AlertDialog(
      title: Text(tr('Press your remote\'s button now...')),
      content: SizedBox(
        width: 420,
        child: Text([
          if (learned != null)
            tr('Learned: {key}', {'key': VoiceKey.describe(learned)}),
          tr('If nothing happens, your TV keeps that button for its own assistant (Fire TV always does). Use Talk to Vesper, the mic in Search, or your phone.'),
        ].join('\n\n')),
      ),
      actions: [
        if (learned != null)
          TextButton(
            onPressed: () {
              unawaited(_storage.setAiLearnedKey(null));
              _close();
            },
            child: Text(tr('Forget the learned button')),
          ),
        TextButton(
          autofocus: true,
          onPressed: _close,
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }
}
