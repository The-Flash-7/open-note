// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/gestures.dart'
    show GestureBinding, PointerScrollEvent, PointerSignalEvent;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/rendering.dart' show ScrollDirection;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:flutter/services.dart';

import '../../agent/harness/agent_types.dart';
import '../../agent/multiagent/profiles.dart';
import '../../ai/models.dart';
import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../data/database/event_dao.dart';
import '../../domain/ai_provider.dart';
import '../../domain/conversation.dart';
import '../../domain/skill.dart';
import '../../domain/tool_call.dart';
import '../common/formats.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../notes/notes_controller.dart';
import '../../services/conversation_exporter.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'ask_views.dart';
import 'assistant_widgets.dart';
import 'chat_controller.dart';
import 'composer_controller.dart';

class AssistantPanel extends StatefulWidget {
  const AssistantPanel({
    super.key,
    required this.chat,
    required this.notes,
    required this.appState,
    this.immersive = false,
    this.compact = false,
    this.active = true,
    this.onClose,
  });

  final ChatController chat;
  final NotesController notes;
  final AppState appState;
  final bool immersive;
  final bool compact;

  /// Whether this is the copy of the conversation the user is looking at.
  ///
  /// The docked panel stays mounted underneath the immersive overlay, so two
  /// panels can exist at once. Only the visible one follows new messages and
  /// records the reading position; otherwise the hidden copy would keep
  /// dragging the saved offset to the bottom.
  final bool active;
  final VoidCallback? onClose;

  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends State<AssistantPanel> {
  /// How many messages the conversation column keeps rendered.
  ///
  /// The list is deliberately *not* a `ListView.builder`: a lazy list can only
  /// guess the height of the parts it has never laid out, so the scroll extent
  /// (and with it the scrollbar thumb) kept changing while scrolling, and a
  /// "jump to latest" could stop a screen short of the end. Rendering a window
  /// of real children inside a scroll view gives an exact extent and keeps the
  /// newest messages laid out, which is where scrolling has to feel steady.
  /// Older history is appended upwards on demand only, so scrolling down never
  /// has to discover new content.
  static const int _windowPage = 40;
  static const double _conversationMaxWidth = 900;

  final ComposerController _input = ComposerController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  bool _attachNote = true;
  // Starts false: the first scroll gesture/position decides whether the list
  // follows the conversation, so a freshly mounted panel does not race its
  // restored offset with an automatic jump to the bottom. A notifier keeps the
  // "jump to latest" button in sync without rebuilding the whole panel on every
  // scroll tick.
  final ValueNotifier<bool> _stick = ValueNotifier<bool>(false);
  bool _drainingPrompt = false;
  bool _restoring = false;
  bool _loadingOlder = false;
  bool _followOnActivate = false;
  String? _conversationId;

  /// The "/" menu. It opens on a slash at a word boundary (the start of the
  /// composer, or after a space), so a skill can also be dropped into the
  /// middle of a sentence.
  ({int start, int end, String query})? _slash;
  int _commandIndex = 0;

  /// Set while the controller is being edited programmatically, so the
  /// selection snap and the menu detection do not fight the change.
  bool _adjusting = false;

  /// Index of the first rendered message in [ChatController.messages].
  int _windowStart = 0;

  /// Message widgets keyed by message identity *and* content revision.
  ///
  /// Rebuilding every bubble for each streamed token would re-parse all of the
  /// markdown above the answer; reusing the identical widget instance lets the
  /// element tree skip those subtrees entirely.
  final Map<String, Widget> _messageCache = {};

  bool get _stickToBottom => _stick.value;
  set _stickToBottom(bool value) => _stick.value = value;

  bool get _commandOpen => _slash != null;

  ChatController get chat => widget.chat;

  @override
  void initState() {
    super.initState();
    chat.addListener(_onChatChanged);
    _scroll.addListener(_onScrollChanged);
    _input.addListener(_onInputChanged);
    _conversationId = chat.current?.id;
    _windowStart = _initialWindowStart();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyScrollOffset();
      _drainQueuedPrompt();
    });
  }

  /// Restores the window that belongs to the remembered reading position.
  ///
  /// The saved offset is only meaningful together with the messages that were
  /// rendered when it was recorded; starting over at the newest window would
  /// clamp it to the end of a much shorter list.
  int _initialWindowStart() {
    final total = chat.messages.length;
    if (total == 0) return 0;
    final saved = chat.scrollPositionFor(
      chat.current?.id,
      immersive: widget.immersive,
    );
    if (saved != null && !saved.atBottom) {
      return saved.windowStart.clamp(0, total - 1);
    }
    return math.max(0, total - _windowPage);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Palette/typography may have changed; the cached bubbles captured the old
    // theme in their build.
    _messageCache.clear();
    _input.tokenNames = () => AppScope.servicesOf(
      context,
    ).skillRegistry.enabled.map((skill) => skill.name).toSet();
    _input.tokenStyle = (context, base) {
      final palette = context.palette;
      return (base ?? const TextStyle()).copyWith(
        color: palette.brandStrong,
        backgroundColor: palette.brandSoft.withValues(alpha: 0.55),
        fontWeight: FontWeight.w600,
      );
    };
  }

  void _onScrollChanged() {
    if (!_scroll.hasClients) return;
    if (widget.active && !_restoring) {
      final distance = _scroll.position.maxScrollExtent - _scroll.offset;
      chat.rememberScrollPosition(
        chat.current?.id,
        _scroll.offset,
        atBottom: distance < 120,
        immersive: widget.immersive,
        windowStart: _windowStart,
      );
    }
  }

  /// Wheel and drag gestures are the only things that decide whether the view
  /// follows the conversation; programmatic jumps must not flip that switch.
  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.reverse) {
        _stickToBottom = false;
      }
    } else if (notification is ScrollEndNotification) {
      _stickToBottom =
          notification.metrics.maxScrollExtent - notification.metrics.pixels <
          120;
      if (notification.metrics.extentBefore <= 0.5) _loadOlderMessages();
    } else if (notification is OverscrollNotification) {
      // Bouncing physics report the top edge this way while the fling is still
      // in progress; waiting for the settle would make the list feel stuck.
      if (notification.metrics.extentBefore <= 0.5) _loadOlderMessages();
    }
    return false;
  }

  /// Prepends the previous page of history and keeps the viewport anchored on
  /// the message the user is reading.
  ///
  /// Newer messages are never loaded lazily, so the content below the viewport
  /// (and therefore the distance to the bottom) is always known exactly.
  void _loadOlderMessages() {
    if (_loadingOlder || _restoring || _windowStart <= 0) return;
    if (!_scroll.hasClients) return;
    _loadingOlder = true;
    final position = _scroll.position;
    final oldMax = position.maxScrollExtent;
    final oldPixels = position.pixels;
    setState(() {
      _windowStart = math.max(0, _windowStart - _windowPage);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadingOlder = false;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final added = position.maxScrollExtent - oldMax;
      if (added <= 0) return;
      _restoring = true;
      position.jumpTo(
        (oldPixels + added).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      _restoring = false;
    });
  }

  /// Puts the list back where the user was reading in this conversation (or at
  /// the newest message when there is no remembered position yet).
  ///
  /// The docked and immersive panels are different widget instances, so
  /// without this every switch to immersive mode rebuilt the list at the top
  /// and then jumped to the bottom.
  void _applyScrollOffset() {
    if (!mounted || !_scroll.hasClients) return;
    final saved = chat.scrollPositionFor(
      chat.current?.id,
      immersive: widget.immersive,
    );
    if (saved == null || saved.atBottom) {
      _scrollToBottom(jump: true);
      return;
    }
    _restoreTo(saved.offset, 0);
  }

  /// Restores [saved], retrying for a frame or two while the freshly built
  /// window finishes laying out (images and web content can still settle).
  void _restoreTo(double saved, int attempt) {
    if (!mounted || !_scroll.hasClients) {
      _restoring = false;
      return;
    }
    _restoring = true;
    final position = _scroll.position;
    final max = position.maxScrollExtent;
    final target = saved.clamp(0.0, max).toDouble();
    if ((position.pixels - target).abs() >= 0.5) {
      position.jumpTo(target);
    }
    _stickToBottom = max - position.pixels < 120;
    if (attempt >= 3 || max >= saved - 1) {
      _restoring = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _restoreTo(saved, attempt + 1);
    });
  }

  @override
  void didUpdateWidget(covariant AssistantPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chat != oldWidget.chat) {
      oldWidget.chat.removeListener(_onChatChanged);
      widget.chat.addListener(_onChatChanged);
    }
    if (!oldWidget.active && widget.active) {
      final follow = _followOnActivate;
      _followOnActivate = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        if (follow) {
          // The reader was parked at the newest message when they left this
          // view; new answers arrived meanwhile, so land on them instead of
          // restoring an offset that now points at older history.
          _scrollToBottom(jump: true);
          return;
        }
        _stickToBottom =
            _scroll.position.maxScrollExtent - _scroll.position.pixels < 120;
      });
    }
  }

  @override
  void dispose() {
    chat.removeListener(_onChatChanged);
    _input.removeListener(_onInputChanged);
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    _stick.dispose();
    super.dispose();
  }

  void _onChatChanged() {
    if (chat.queuedPrompt != null && !chat.streaming && !chat.compacting) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _drainQueuedPrompt());
    }
    final conversationId = chat.current?.id;
    final switched = conversationId != _conversationId;
    if (switched) {
      _conversationId = conversationId;
      _messageCache.clear();
      final nextStart = _initialWindowStart();
      if (nextStart != _windowStart) {
        // Rebuild before the restore runs: the saved offset belongs to the
        // window that is about to be rendered.
        setState(() => _windowStart = nextStart);
      }
    }
    // No clients means the welcome view is still on screen and the message
    // list is about to be created; position it once it exists.
    if (switched || !_scroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyScrollOffset();
      });
      return;
    }
    if (!widget.active) {
      // Remember that this view was following the conversation; when it is
      // shown again it should land on the newest message (see didUpdateWidget).
      if (_stickToBottom) _followOnActivate = true;
      return;
    }
    if (!_stickToBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // While the answer streams in the tail grows every few milliseconds;
      // animating after each token fights the previous animation and reads as
      // jitter, so follow with plain jumps until the run is over.
      _scrollToBottom(jump: chat.streaming);
    });
  }

  /// A prompt queued by the command palette enters through this path so the
  /// assistant keeps ownership of note attachment and composing state.
  Future<void> _drainQueuedPrompt() async {
    if (!mounted || _drainingPrompt || chat.streaming || chat.compacting)
      return;
    final prompt = chat.takeQueuedPrompt();
    if (prompt == null) return;
    _drainingPrompt = true;
    _input.text = prompt;
    _stickToBottom = true;
    try {
      await _send();
    } finally {
      _drainingPrompt = false;
    }
  }

  void _scrollToBottom({bool jump = false}) {
    if (!_scroll.hasClients) return;
    _stickToBottom = true;
    final position = _scroll.position;
    final target = position.maxScrollExtent;
    if (jump) {
      if ((position.pixels - target).abs() > 0.5) position.jumpTo(target);
      _settleAtBottom(0);
      return;
    }
    if ((position.pixels - target).abs() <= 0.5) return;
    _scroll.animateTo(
      target,
      duration: AppTokens.motionNormal,
      curve: AppTokens.curveStandard,
    );
  }

  /// Nudges the viewport onto the very end after the window has laid out.
  ///
  /// The extent is exact for the rendered window, but the newest bubble can
  /// still change height after the first frame (images, streaming text, a
  /// freshly attached tool card), so one or two follow-up jumps are enough.
  void _settleAtBottom(int attempt) {
    if (!mounted || !_scroll.hasClients || attempt >= 2) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (position.maxScrollExtent - position.pixels <= 1) {
        _stickToBottom = true;
        return;
      }
      position.jumpTo(position.maxScrollExtent);
      _settleAtBottom(attempt + 1);
    });
  }

  Future<void> _send({String? directive}) async {
    final text = _input.text.trim();
    if (text.isEmpty || chat.streaming) return;
    if (chat.compacting) {
      // The conversation is being summarised; hold the prompt at the chat
      // level so it is sent the moment the compaction lands.
      chat.queuePrompt(text);
      _input.clear();
      _closeSlash();
      AppToast.show(context, '正在压缩上下文，完成后再发送', type: AppToastType.info);
      return;
    }
    if (_isCompactCommand(text)) {
      _input.clear();
      _closeSlash();
      await _compactConversation();
      return;
    }
    final skills = _skillsIn(text);
    _input.clear();
    _closeSlash();
    _stickToBottom = true;
    if (widget.notes.dirty) await widget.notes.flush();
    await chat.send(
      text: text,
      noteId: _attachNote ? widget.appState.selectedNoteId : null,
      skills: skills,
      directive: directive,
    );
  }

  /// Runs a 问答 learning action: the transcript shows the short label, the
  /// model gets the detailed instruction through the context block.
  Future<void> _sendAction(AskLearningAction action) async {
    if (chat.streaming) return;
    _input.text = action.label;
    await _send(directive: action.directive);
  }

  void _runLearningAction(AskLearningAction action) {
    unawaited(_sendAction(action));
  }

  Future<void> _openNoteById(String id) async {
    await widget.notes.flush();
    widget.appState.setSection(AppSection.notes);
    widget.appState.selectNote(id);
  }

  bool _isCompactCommand(String text) => text == '/compact' || text == '/压缩';

  /// Skills the user attached to this turn.
  ///
  /// The message itself is sent exactly as typed: the names are handed to the
  /// harness, which puts the "load the body with skill_view first" directive in
  /// the system prompt. Splitting the two is what keeps the extra sentence out
  /// of the bubble the user sees (and out of the conversation history).
  List<String> _skillsIn(String text) {
    final names = <String>{
      for (final token in _input.tokensIn(text)) token.name,
    };
    final match = RegExp(r'^/([^\s]+)').firstMatch(text.trimLeft());
    if (match != null) {
      final name = match.group(1) ?? '';
      if (AppScope.servicesOf(context).skillRegistry.get(name) != null) {
        names.add(name);
      }
    }
    return names.toList();
  }

  void _onInputChanged() {
    if (_adjusting) return;
    _snapCaretOutOfToken();
    _updateSlash();
  }

  /// Keeps the caret out of the middle of a token.
  void _snapCaretOutOfToken() {
    final selection = _input.selection;
    if (!selection.isValid) return;
    if (!selection.isCollapsed) {
      _input.lastCaret = selection.baseOffset;
      return;
    }
    final offset = selection.baseOffset;
    final snapped = _input.snapCaret(offset, previous: _input.lastCaret);
    if (snapped == offset) {
      _input.lastCaret = offset;
      return;
    }
    _moveCaret(snapped);
  }

  void _moveCaret(int offset) {
    _adjusting = true;
    _input.selection = TextSelection.collapsed(offset: offset);
    _adjusting = false;
    _input.lastCaret = offset;
  }

  /// Finds the `/` token the caret is currently inside, if any.
  ({int start, int end, String query})? _slashTriggerAt(
    String text,
    int caret,
  ) {
    if (caret <= 0 || caret > text.length) return null;
    var start = -1;
    for (var i = caret - 1; i >= 0; i--) {
      final char = text[i];
      if (char == ' ' || char == '\n' || char == '\t') return null;
      if (char == '/') {
        start = i;
        break;
      }
    }
    if (start < 0) return null;
    if (start > 0) {
      final before = text[start - 1];
      final spaced = before == ' ' || before == '\n' || before == '\t';
      if (!spaced && ComposerController.isWordChar(before)) return null;
    }
    final query = text.substring(start + 1, caret);
    if (query.contains('/')) return null;
    return (start: start, end: caret, query: query);
  }

  void _updateSlash() {
    final value = _input.value;
    final selection = value.selection;
    final text = value.text;
    final trigger = selection.isValid && selection.isCollapsed
        ? _slashTriggerAt(text, selection.end)
        : null;
    if (trigger == null && _slash == null) return;
    setState(() {
      _slash = trigger;
      _commandIndex = 0;
    });
  }

  void _closeSlash() {
    if (_slash == null) return;
    setState(() => _slash = null);
  }

  List<_SlashItem> _slashItems(BuildContext context) {
    final query = (_slash?.query ?? '').trim().toLowerCase();
    final trigger = _slash;
    final text = _input.text;
    // A command rewrites the conversation, so it only makes sense when the
    // composer holds nothing else.
    final commandsAllowed =
        trigger != null &&
        text.substring(0, trigger.start).trim().isEmpty &&
        text.substring(trigger.end).trim().isEmpty;
    final items = <_SlashItem>[
      if (commandsAllowed)
        const _SlashItem(
          name: 'compact',
          description: '压缩会话上下文：保真摘要较早的对话，保留最近的消息',
          icon: Icons.compress_rounded,
          command: true,
        ),
      for (final skill in AppScope.servicesOf(context).skillRegistry.enabled)
        _SlashItem(
          name: skill.name,
          description: skill.description,
          icon: Icons.auto_awesome_outlined,
          tags: skill.manifest.tags,
        ),
    ];
    final matched = query.isEmpty
        ? items
        : items
              .where(
                (item) =>
                    item.name.toLowerCase().contains(query) ||
                    item.description.toLowerCase().contains(query),
              )
              .toList();
    return matched.take(6).toList();
  }

  Future<void> _applySlash(_SlashItem item) async {
    final trigger = _slash;
    if (item.command) {
      _input.clear();
      _closeSlash();
      await _compactConversation();
      return;
    }
    final text = _input.text;
    final start = trigger?.start ?? text.length;
    final end = trigger?.end ?? text.length;
    final before = text.substring(0, start);
    final after = text.substring(end);
    final lead = before.isEmpty || _isSpace(before[before.length - 1])
        ? ''
        : ' ';
    final inserted = '$lead${item.name} ';
    final newText = '$before$inserted$after';
    _adjusting = true;
    _input.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: before.length + inserted.length,
      ),
    );
    _adjusting = false;
    _input.lastCaret = before.length + inserted.length;
    _closeSlash();
    _inputFocus.requestFocus();
  }

  bool _isSpace(String char) => char == ' ' || char == '\n' || char == '\t';

  /// Deletes and arrows treat a skill token as one character.
  bool _handleTokenEditing(KeyEvent event) {
    final key = event.logicalKey;
    final backspace = key == LogicalKeyboardKey.backspace;
    final forward = key == LogicalKeyboardKey.delete;
    final left = key == LogicalKeyboardKey.arrowLeft;
    final right = key == LogicalKeyboardKey.arrowRight;
    if (!backspace && !forward && !left && !right) return false;
    final value = _input.value;
    final tokens = _input.tokensIn(value.text);
    if (tokens.isEmpty) return false;
    final selection = value.selection;
    if (!selection.isValid) return false;
    if (left || right) {
      // Shift+arrow extends a selection; do not collapse it into a jump.
      if (!selection.isCollapsed || HardwareKeyboard.instance.isShiftPressed) {
        return false;
      }
      final offset = selection.baseOffset;
      final token = left
          ? _input.tokenEndingAt(offset, tokens)
          : _input.tokenStartingAt(offset, tokens);
      if (token == null) return false;
      _moveCaret(left ? token.start : token.end);
      return true;
    }
    final range = _input.deletionRange(selection, backspace: backspace);
    if (range == null) return false;
    final text = value.text;
    _adjusting = true;
    _input.value = TextEditingValue(
      text: text.replaceRange(range.start, range.end, ''),
      selection: TextSelection.collapsed(offset: range.caret),
    );
    _adjusting = false;
    _input.lastCaret = range.caret;
    _updateSlash();
    return true;
  }

  Future<void> _compactConversation() async {
    if (chat.compacting) return;
    final report = await chat.compactConversation();
    if (!mounted) return;
    // Success is reported in the transcript itself (one quiet line, next to
    // the summary), not as a toast: the toast duplicated the same numbers in
    // a different wording and covered the composer while the ring was
    // updating.
    if (report == null) {
      AppToast.show(context, '当前没有可压缩的内容', type: AppToastType.warning);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_commandOpen) {
      final items = _slashItems(context);
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _closeSlash();
        return KeyEventResult.handled;
      }
      if (items.isNotEmpty) {
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          setState(() => _commandIndex = (_commandIndex + 1) % items.length);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          setState(
            () => _commandIndex =
                (_commandIndex - 1 + items.length) % items.length,
          );
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.tab) {
          if (!HardwareKeyboard.instance.isShiftPressed) {
            _applySlash(items[_commandIndex.clamp(0, items.length - 1)]);
            return KeyEventResult.handled;
          }
        }
      }
    }
    if (_handleTokenEditing(event)) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: chat,
      builder: (context, _) {
        if (widget.immersive) return _buildImmersive(context);
        return _buildPanel(context);
      },
    );
  }

  Widget _buildPanel(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(left: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          _ImmersiveHandle(
            immersive: false,
            onTap: widget.appState.toggleImmersive,
          ),
          Expanded(
            child: Column(
              children: [
                _buildHeader(context),
                Divider(height: 1, color: palette.border),
                AskModeBar(chat: chat, notes: widget.notes),
                Expanded(child: _buildMessageArea(context)),
                _buildBottom(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImmersive(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette.canvas,
            Color.alphaBlend(
              palette.brand.withValues(alpha: 0.05),
              palette.canvas,
            ),
            palette.canvas,
          ],
        ),
      ),
      child: Column(
        children: [
          _buildHeader(context, immersive: true),
          AskModeBar(chat: chat, notes: widget.notes, immersive: true),
          // The message list spans the whole page and adds the side padding
          // itself, so a wheel or a trackpad gesture over the empty gutters
          // still lands on the list instead of on nothing.
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showRail =
                    chat.mode == AgentMode.ask && constraints.maxWidth >= 1040;
                final body = Column(
                  children: [
                    Expanded(
                      child: _buildMessageArea(context, immersive: true),
                    ),
                    Listener(
                      // The composer stays a centered column; the page margins
                      // around it forward the wheel to the conversation. A
                      // scrollable under the pointer (the text field) wins the
                      // signal first, so this never scrolls twice.
                      behavior: HitTestBehavior.translucent,
                      onPointerSignal: _scrollWithPointerSignal,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: _conversationMaxWidth,
                          ),
                          child: _buildBottom(context, immersive: true),
                        ),
                      ),
                    ),
                  ],
                );
                // Keep the message column under the same Row/Expanded path
                // whether or not the learning rail is visible. Returning
                // `body` directly in Agent mode and wrapping it in a Row in
                // 问答 mode reparents the scroll view, so switching modes
                // rebuilt it at offset 0 and then animated to the bottom.
                //
                // The rail is always mounted and its slot animates between 0
                // and its width. Letting the slot change instantly made the
                // conversation jump between centered and left-aligned; the
                // reveal instead lets the transcript reflow at the same pace
                // as the rail slides in or out.
                return Row(
                  children: [
                    Expanded(child: body),
                    _StudyRailReveal(
                      visible: showRail,
                      width: AskStudyRail.railWidth,
                      reduceMotion: AppScope.servicesOf(
                        context,
                      ).settings.settings.reduceMotion,
                      child: AnimatedBuilder(
                        animation: widget.notes,
                        builder: (context, _) => AskStudyRail(
                          chat: chat,
                          notes: widget.notes,
                          onAction: _runLearningAction,
                          onCitation: _openCitation,
                          onOpenNote: _openNoteById,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _scrollWithPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta = event.scrollDelta.dy;
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.position.pointerScroll(delta);
    });
  }

  Widget _buildHeader(BuildContext context, {bool immersive = false}) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final profileId =
        chat.profileId ??
        AppScope.servicesOf(context).settings.settings.defaultAgentId;
    final profile = AppScope.servicesOf(context).profiles.firstWhere(
      (p) => p.id == profileId,
      orElse: () => AppScope.servicesOf(context).profiles.first,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        immersive ? 24 : 14,
        14,
        immersive ? 24 : 10,
        12,
      ),
      child: Row(
        children: [
          if (immersive)
            IconButton(
              tooltip: context.tr('退出沉浸模式'),
              onPressed: widget.appState.toggleImmersive,
              icon: const Icon(
                Icons.keyboard_double_arrow_right_rounded,
                size: 20,
              ),
            ),
          const CiciAvatar(size: 36, showStatus: true),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Cici',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: palette.brandSoft,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'AI',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.brandStrong,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    // The expert used to share the line below with the model,
                    // which left too little room for either name. It now sits
                    // on the title line, where there is free space, and the
                    // model gets the full width underneath.
                    Flexible(
                      child: _ExpertSwitcher(
                        chat: chat,
                        profiles: AppScope.servicesOf(context).profiles,
                        currentId: profile.id,
                        currentIcon: _profileIcon(profile.icon),
                        iconFor: _profileIcon,
                      ),
                    ),
                  ],
                ),
                _ChatModelSwitcher(chat: chat),
              ],
            ),
          ),
          _HeaderIcon(
            icon: Icons.history_rounded,
            tooltip: context.tr('历史对话'),
            onTap: () => _showHistory(context),
          ),
          _HeaderIcon(
            icon: Icons.add_comment_outlined,
            tooltip: context.tr('新对话'),
            onTap: () async {
              await chat.newConversation();
              _scrollToBottom(jump: true);
            },
          ),
          if (immersive)
            _HeaderIcon(
              icon: Icons.open_in_full_rounded,
              tooltip: context.tr('切换沉浸模式'),
              onTap: widget.appState.toggleImmersive,
            )
          else
            _HeaderIcon(
              icon: Icons.fullscreen_rounded,
              tooltip: context.tr('沉浸式 Agent 模式'),
              onTap: widget.appState.toggleImmersive,
            ),
          if (!immersive)
            _HeaderIcon(
              icon: Icons.close_rounded,
              tooltip: context.tr('收起'),
              onTap: widget.onClose ?? widget.appState.closeAssistant,
            ),
        ],
      ),
    );
  }

  IconData _profileIcon(String icon) => switch (icon) {
    'groups' => Icons.groups_outlined,
    'travel_explore' => Icons.travel_explore_rounded,
    'edit_note' => Icons.edit_note_rounded,
    'school' => Icons.school_outlined,
    'event_note' => Icons.event_note_rounded,
    'inventory_2' => Icons.inventory_2_outlined,
    _ => Icons.auto_awesome_rounded,
  };

  Widget _buildMessageArea(BuildContext context, {bool immersive = false}) {
    final palette = context.palette;
    final messages = chat.messages;
    final showWelcome =
        messages.isEmpty &&
        !chat.streaming &&
        chat.streamingText.isEmpty &&
        chat.liveTools.isEmpty;
    final welcome = chat.mode == AgentMode.ask
        ? AskWelcomeView(
            notes: widget.notes,
            attachNote: _attachNote,
            onToggleAttach: () => setState(() => _attachNote = !_attachNote),
            onAction: _runLearningAction,
            onOpenNote: _openNoteById,
          )
        : _WelcomeView(
            notes: widget.notes,
            attachNote: _attachNote,
            onToggleAttach: () => setState(() => _attachNote = !_attachNote),
            onSuggestion: (text) {
              _input.text = text;
              _send();
            },
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Immersive mode lays the conversation out as one 900px column in the
        // middle of the page; the padding is part of the scrollable so the
        // gutters belong to it.
        final horizontal = immersive
            ? math.max(24.0, (constraints.maxWidth - _conversationMaxWidth) / 2)
            : 12.0;
        if (showWelcome) {
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: immersive ? _conversationMaxWidth : double.infinity,
              ),
              child: welcome,
            ),
          );
        }
        return Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: _onScrollNotification,
              // Immersive mode reads as a page, not as a scrollable panel, so
              // the desktop scrollbar would sit on top of the prose. The wheel
              // and trackpad still work; only the thumb is hidden.
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: !immersive),
                child: immersive
                    ? ShaderMask(
                        // 柔和渐隐: the last strip of the transcript dissolves
                        // into the page instead of ending on a hard edge where
                        // the composer begins. Masking the content (rather than
                        // painting a gradient over it) keeps working on the
                        // page's own tinted background in both themes.
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (rect) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: const [
                            Colors.white,
                            Colors.white,
                            Color(0x00FFFFFF),
                          ],
                          stops: [
                            0,
                            math
                                .max(
                                  0.001,
                                  (rect.height - 56) / math.max(rect.height, 1),
                                )
                                .clamp(0.001, 0.999),
                            1,
                          ],
                        ).createShader(rect),
                        child: _conversationScroll(context, horizontal),
                      )
                    : _conversationScroll(context, horizontal),
              ),
            ),
            Positioned(
              right: horizontal + 8,
              bottom: 12,
              child: ValueListenableBuilder<bool>(
                valueListenable: _stick,
                builder: (context, stick, _) => AnimatedOpacity(
                  opacity: stick ? 0 : 1,
                  duration: AppTokens.motionFast,
                  child: FloatingActionButton.small(
                    onPressed: _scrollToBottom,
                    backgroundColor: palette.surfaceElevated,
                    foregroundColor: palette.textSecondary,
                    child: const Icon(Icons.arrow_downward_rounded, size: 16),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _conversationScroll(BuildContext context, double horizontal) {
    return SingleChildScrollView(
      controller: _scroll,
      // Bouncing physics keeps the momentum and the elastic edges of a native
      // conversation instead of stopping dead at the top.
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      // The extra bottom room lets the newest line sit above the fade instead
      // of being permanently dimmed at rest.
      padding: EdgeInsets.fromLTRB(
        horizontal,
        12,
        horizontal,
        widget.immersive ? 76 : 20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _visibleMessages(context),
      ),
    );
  }

  /// The messages currently in the layout: the newest window plus the live tail.
  List<Widget> _visibleMessages(BuildContext context) {
    final messages = chat.messages;
    final start = _windowStart.clamp(0, messages.length);
    var lastAssistant = '';
    for (var index = messages.length - 1; index >= 0; index--) {
      final message = messages[index];
      if (message.role == MessageRole.assistant &&
          message.content.trim().isNotEmpty) {
        lastAssistant = message.id;
        break;
      }
    }
    return [
      for (var index = start; index < messages.length; index++)
        _messageTile(
          context,
          messages[index],
          isLastAssistant: messages[index].id == lastAssistant,
        ),
      _buildTail(context),
    ];
  }

  Widget _messageTile(
    BuildContext context,
    ChatMessage message, {
    bool isLastAssistant = false,
  }) {
    final key =
        '${message.id}|${message.content.hashCode}|${message.content.length}'
        '|${message.status.name}|${message.thinking?.length ?? 0}'
        '|${message.citations.length}|${message.toolCalls.length}'
        '|${message.artifacts.length}|$isLastAssistant|${chat.mode.name}';
    final cached = _messageCache[key];
    if (cached != null) return cached;
    if (_messageCache.length > 600) _messageCache.clear();
    // Keyed by message identity: cards keep their own expanded state when the
    // rendered window grows upwards, instead of inheriting the state of the
    // message that used to sit at the same position.
    final tile = KeyedSubtree(
      key: ValueKey('msg:${message.id}'),
      child: _buildMessage(context, message, isLastAssistant: isLastAssistant),
    );
    _messageCache[key] = tile;
    return tile;
  }

  Widget _buildMessage(
    BuildContext context,
    ChatMessage message, {
    bool isLastAssistant = false,
  }) {
    if (message.role == MessageRole.user) {
      return UserMessageBubble(message: message);
    }
    if (message.role == MessageRole.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
        child: Center(
          child: Text(
            message.content,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: context.palette.textTertiary,
            ),
          ),
        ),
      );
    }
    if (message.role == MessageRole.tool) {
      final tool = AppScope.servicesOf(
        context,
      ).toolRegistry.get(message.toolName ?? '');
      return ToolExecutionCard(
        name: message.toolName ?? '',
        label: tool?.label ?? message.toolName ?? '工具',
        status: message.status == MessageStatus.error ? 'error' : 'ok',
        summary: message.content,
      );
    }
    if (message.content.trim().isEmpty && message.toolCalls.isNotEmpty) {
      return const SizedBox.shrink();
    }
    final bubble = AssistantMessageBubble(
      message: message,
      noteId: widget.appState.selectedNoteId,
      onCitationTap: _openCitation,
    );
    if (!isLastAssistant ||
        chat.mode != AgentMode.ask ||
        chat.streaming ||
        message.content.trim().isEmpty ||
        message.content.startsWith('你的笔记里没有找到能回答')) {
      // A strict 问答 gap is not something to quiz the user on; the useful
      // next step is the toggle in the mode bar, not another learning prompt.
      return bubble;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bubble,
        StudyFollowUps(onAction: _runLearningAction),
      ],
    );
  }

  /// Opens the note behind a citation, or explains why it cannot open.
  ///
  /// A citation can outlive its note: the note may be in the trash or gone, and
  /// silently moving a selection to an id the list no longer shows looked like
  /// the chip was broken.
  Future<void> _openCitation(Citation citation) async {
    final services = AppScope.servicesOf(context);
    final note = await services.notes.get(citation.noteId);
    if (!mounted) return;
    widget.appState.setSection(AppSection.notes);
    if (note == null) {
      AppToast.show(context, '这篇笔记已被删除', type: AppToastType.warning);
      return;
    }
    if (note.isDeleted) {
      widget.notes.setFilter(NoteFilter.trash);
      final title = note.title.trim();
      final label = title.startsWith('《') && title.endsWith('》')
          ? title
          : '《$title》';
      AppToast.show(
        context,
        '$label在回收站里，可在列表里恢复',
        type: AppToastType.warning,
        duration: const Duration(seconds: 5),
      );
    }
    widget.appState.selectNote(citation.noteId);
  }

  Widget _buildTail(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chat.mode == AgentMode.ask &&
            chat.streaming &&
            chat.liveEvidence.isNotEmpty)
          EvidenceShelf(
            citations: chat.liveEvidence,
            weakCount: chat.liveWeakEvidence,
            onTap: _openCitation,
          ),
        for (final tool in chat.liveTools)
          ToolExecutionCard(
            key: ValueKey('live:${tool.id}'),
            name: tool.name,
            label: tool.label,
            status: tool.status,
            summary: tool.summary,
            running: tool.isRunning,
          ),
        // Thinking belongs above the answer, exactly where it sits once the
        // turn is persisted. Rendering it after the streaming text made the
        // block ride the growing answer and then jump to the top at the end.
        if (chat.thinkingText.isNotEmpty && chat.streaming)
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 4, 20, 0),
            child: ThinkingDisclosure(text: chat.thinkingText),
          ),
        if (chat.streaming && chat.streamingText.isNotEmpty)
          AssistantMessageBubble(
            message: ChatMessage(
              id: 'streaming',
              conversationId: chat.current?.id ?? '',
              role: MessageRole.assistant,
              content: chat.streamingText,
              createdAt: DateTime.now(),
            ),
            streaming: true,
            noteId: widget.appState.selectedNoteId,
          )
        else if (shouldShowTypingDots(
          streaming: chat.streaming,
          streamingText: chat.streamingText,
          liveTools: chat.liveTools,
        ))
          const Padding(
            padding: EdgeInsets.fromLTRB(40, 12, 20, 12),
            child: TypingDots(),
          ),
        for (final notice in chat.notices)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 12,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    notice,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),
          ),
        for (final detected in chat.detected)
          CommitmentCard(
            event: detected,
            onAccept: () async {
              final creation = await chat.acceptDetected(detected);
              if (!context.mounted) return;
              if (creation != null && !creation.created) {
                AppToast.show(
                  context,
                  '这条待办已经在任务列表里了',
                  type: AppToastType.success,
                );
                return;
              }
              final schedule = creation?.schedule;
              if (schedule == null) {
                AppToast.show(context, '已添加到任务', type: AppToastType.success);
                return;
              }
              if (schedule.ok) {
                AppToast.show(
                  context,
                  schedule.provider == 'ics'
                      ? '已添加到任务，并导出日历文件'
                      : '已添加到任务，并写入系统${detected.kind == 'calendar' ? '日历' : '提醒'}',
                  type: AppToastType.success,
                );
                return;
              }
              AppToast.show(
                context,
                '已添加到任务，但系统${detected.kind == 'calendar' ? '日历' : '提醒'}未写入：${schedule.message ?? '未知原因'}',
                type: AppToastType.warning,
                duration: const Duration(seconds: 7),
              );
            },
            onDismiss: () => chat.dismissDetected(detected),
          ),
        if (chat.pendingMemories.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 8, 20, 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.brandSoft,
                borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                border: Border.all(color: palette.brand.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.psychology_alt_rounded,
                        size: 15,
                        color: palette.brandStrong,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Cici 想记住 ${chat.pendingMemories.length} 条信息',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: palette.brandStrong,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (final memory in chat.pendingMemories.take(4))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '· ${memory.title}：${memory.content}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: () async {
                          await chat.acceptMemories();
                          if (context.mounted) {
                            AppToast.show(
                              context,
                              '已写入长期记忆',
                              type: AppToastType.success,
                            );
                          }
                        },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: Theme.of(context).textTheme.labelSmall,
                        ),
                        child: const Text('记住'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: chat.dismissMemories,
                        child: const Text('忽略'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (chat.newMemories.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 8, 20, 8),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.brandSoft,
                borderRadius: BorderRadius.circular(AppTokens.radiusMD),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.psychology_alt_rounded,
                    size: 15,
                    color: palette.brandStrong,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '已更新 ${chat.newMemories.length} 条长期记忆',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.brandStrong,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      chat.clearNewMemories();
                      widget.appState.setSection(AppSection.memory);
                    },
                    child: const Text('查看'),
                  ),
                ],
              ),
            ),
          ),
        if (chat.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 8, 20, 8),
            child: Text(
              chat.error!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: palette.danger),
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildBottom(BuildContext context, {bool immersive = false}) {
    final palette = context.palette;
    return Container(
      padding: EdgeInsets.fromLTRB(
        immersive ? 24 : 12,
        8,
        immersive ? 24 : 12,
        immersive ? 20 : 12,
      ),
      decoration: immersive
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: palette.border)),
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (chat.compacting)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _CompactionBanner(chat: chat),
            ),
          if (chat.pendingApproval != null)
            ApprovalCard(
              request: chat.pendingApproval!.request,
              onApprove: () => chat.resolveApproval(true),
              onApproveAlways: () =>
                  chat.resolveApproval(true, alwaysAllow: true),
              onReject: () => chat.resolveApproval(false),
            ),
          if (_attachNote && widget.appState.selectedNoteId != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.push_pin_outlined,
                    size: 12,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      chat.mode == AgentMode.ask
                          ? '学习材料：${widget.notes.selected?.title ?? '当前笔记'}'
                          : '正在参考：${widget.notes.selected?.title ?? '当前笔记'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 10,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: () => setState(() => _attachNote = false),
                    child: Icon(
                      Icons.close_rounded,
                      size: 12,
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          if (chat.streaming && chat.pendingApproval == null)
            RunStatusBar(label: chat.runStatusLabel),
          Container(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusLG),
              border: Border.all(
                color: _inputFocus.hasFocus
                    ? palette.brand.withValues(alpha: 0.6)
                    : palette.border,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            child: Column(
              children: [
                if (_commandOpen)
                  _SlashMenu(
                    items: _slashItems(context),
                    index: _commandIndex,
                    onHover: (index) => setState(() => _commandIndex = index),
                    onPick: _applySlash,
                  ),
                Focus(
                  onKeyEvent: _onKey,
                  child: TextField(
                    controller: _input,
                    focusNode: _inputFocus,
                    minLines: 1,
                    maxLines: 6,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    style: Theme.of(context).textTheme.bodyMedium,
                    decoration: InputDecoration(
                      hintText: chat.mode == AgentMode.ask
                          ? context.tr('就你的笔记提问，我会引用原文…')
                          : context.tr('问点什么，/ 调用命令，或让 Cici 帮你操作笔记…'),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      hintStyle: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: palette.textTertiary),
                    ),
                  ),
                ),
                Row(
                  children: [
                    _ComposerAction(
                      icon: chat.mode == AgentMode.ask
                          ? Icons.auto_stories_outlined
                          : Icons.note_alt_outlined,
                      label: chat.mode == AgentMode.ask ? '材料' : '笔记',
                      selected: _attachNote,
                      onTap: () => setState(() => _attachNote = !_attachNote),
                    ),
                    const Spacer(),
                    if (chat.streaming)
                      IconButton(
                        tooltip: context.tr('停止'),
                        onPressed: chat.stop,
                        icon: const Icon(Icons.stop_circle_outlined, size: 22),
                        color: palette.danger,
                      )
                    else
                      IconButton(
                        tooltip: context.tr('发送'),
                        onPressed: _send,
                        icon: const Icon(Icons.arrow_upward_rounded, size: 19),
                        style: IconButton.styleFrom(
                          backgroundColor: palette.brand,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(32, 32),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Row(
              children: [
                Text(
                  chat.mode == AgentMode.ask
                      ? '问答 · 只读本地笔记 · Enter 发送'
                      : 'Enter 发送 · Shift+Enter 换行',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 9.5,
                  ),
                ),
                const Spacer(),
                if (chat.contextTokens > 0 || chat.usage.totalTokens > 0)
                  _TokenMeter(
                    usage: chat.usage,
                    used: chat.contextTokens,
                    contextWindow: chat.contextWindow,
                    model: chat.activeModel,
                    conversationTokens: chat.conversationTokens,
                    usageTotals: chat.conversationUsage,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Writes the conversation as a zip (readable markdown + full JSON) through
  /// the native save panel.
  Future<void> _exportConversation(
    BuildContext context,
    Conversation conversation,
  ) async {
    const exporter = ConversationExporter();
    try {
      final messages = conversation.id == chat.current?.id
          ? chat.messages
          : await AppScope.servicesOf(
              context,
            ).conversations.messages(conversation.id, limit: 5000);
      final bytes = exporter.build(
        conversation: conversation,
        messages: messages,
      );
      // The save panel still lets the user pick a one-off location; it just
      // opens in the export folder configured in settings (Downloads by
      // default) instead of somewhere nobody expects.
      final target = AppScope.servicesOf(context).system.exportDirectory;
      final uri = await FilePicker.saveFile(
        dialogTitle: context.tr('导出对话'),
        fileName: exporter.suggestFileName(conversation),
        initialDirectory: target != null && target.existsSync()
            ? target.path
            : null,
        bytes: bytes,
        mimeType: 'application/zip',
      );
      if (uri == null || !context.mounted) return;
      final path = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
      AppToast.show(
        context,
        '已导出 ${messages.length} 条消息到 $path',
        type: AppToastType.success,
        duration: const Duration(seconds: 6),
      );
    } catch (error) {
      if (!context.mounted) return;
      AppToast.show(context, '导出失败：$error', type: AppToastType.error);
    }
  }

  Future<void> _showHistory(BuildContext context) async {
    await showAppDialog<void>(
      context: context,
      title: '历史对话',
      maxWidth: 520,
      child: SizedBox(
        height: 420,
        child: AnimatedBuilder(
          animation: chat,
          builder: (context, _) => ListView.builder(
            itemCount: chat.conversations.length,
            itemBuilder: (context, index) {
              final conversation = chat.conversations[index];
              final selected = conversation.id == chat.current?.id;
              return ListTile(
                selected: selected,
                selectedTileColor: context.palette.brandSoft.withValues(
                  alpha: 0.6,
                ),
                leading: Icon(
                  conversation.mode == 'ask'
                      ? Icons.menu_book_outlined
                      : Icons.bolt_outlined,
                  size: 18,
                  color: conversation.mode == 'ask'
                      ? context.palette.info
                      : context.palette.textTertiary,
                ),
                title: Text(
                  conversation.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${conversation.mode == 'ask' ? '问答' : 'Agent'} · '
                  '${Formats.relativeTime(conversation.updatedAt)}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: context.tr('导出为 zip'),
                      onPressed: () =>
                          _exportConversation(context, conversation),
                      icon: const Icon(Icons.ios_share_rounded, size: 15),
                    ),
                    IconButton(
                      tooltip: context.tr('删除对话'),
                      onPressed: () async {
                        if (await showConfirmDialog(
                          context,
                          title: '删除对话？',
                          message: '这段对话及其消息将被删除。',
                          confirmLabel: '删除',
                          destructive: true,
                        )) {
                          await chat.deleteConversation(conversation.id);
                        }
                      },
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    ),
                  ],
                ),
                onTap: () async {
                  await chat.selectConversation(conversation.id);
                  if (context.mounted) Navigator.of(context).pop();
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _WelcomeView extends StatelessWidget {
  const _WelcomeView({
    required this.notes,
    required this.attachNote,
    required this.onToggleAttach,
    required this.onSuggestion,
  });

  final NotesController notes;
  final bool attachNote;
  final VoidCallback onToggleAttach;
  final ValueChanged<String> onSuggestion;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final suggestions = <({IconData icon, String title, String prompt})>[
      (
        icon: Icons.summarize_outlined,
        title: '总结当前笔记',
        prompt: '帮我总结当前打开的这篇笔记，提炼核心观点和下一步行动。',
      ),
      (
        icon: Icons.travel_explore_rounded,
        title: '找相关笔记',
        prompt: '帮我找出与当前笔记主题相关的其他笔记，并说明关联。',
      ),
      (
        icon: Icons.event_note_rounded,
        title: '整理会议纪要',
        prompt: '把当前笔记整理成会议纪要，提取决议、待办和未决问题。',
      ),
      (
        icon: Icons.checklist_rounded,
        title: '生成待办',
        prompt: '从当前笔记中提取可以执行的待办事项，并询问我要不要加入任务。',
      ),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        children: [
          const SizedBox(height: 14),
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: palette.brand.withValues(alpha: 0.18),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: const CiciAvatar(size: 84),
          ),
          const SizedBox(height: 16),
          Text(
            'Hi，我是 Cici',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '你的笔记 Agent。可以帮你找、读、整理、连接，\n也能记住你的偏好并主动跟进。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
          if (notes.selected != null) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: onToggleAttach,
              borderRadius: BorderRadius.circular(AppTokens.radiusFull),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: attachNote ? palette.brandSoft : palette.surfaceSunken,
                  borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                  border: Border.all(
                    color: attachNote
                        ? palette.brand.withValues(alpha: 0.35)
                        : palette.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      attachNote
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      size: 13,
                      color: attachNote
                          ? palette.brandStrong
                          : palette.textTertiary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '参考《${notes.selected!.title}》',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: attachNote
                            ? palette.brandStrong
                            : palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                mainAxisExtent: 46,
                children: [
                  for (final suggestion in suggestions)
                    _SuggestionCard(
                      icon: suggestion.icon,
                      title: suggestion.title,
                      onTap: () => onSuggestion(suggestion.prompt),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SuggestionCard extends StatefulWidget {
  const _SuggestionCard({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  State<_SuggestionCard> createState() => _SuggestionCardState();
}

class _SuggestionCardState extends State<_SuggestionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTokens.motionFast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered ? palette.brandSoft : palette.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusMD),
            border: Border.all(
              color: _hovered
                  ? palette.brand.withValues(alpha: 0.35)
                  : palette.border,
            ),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 15, color: palette.brandStrong),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Icons.arrow_forward_rounded,
                size: 11,
                color: palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 17, color: context.palette.textTertiary),
        ),
      ),
    );
  }
}

class _ComposerAction extends StatelessWidget {
  const _ComposerAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTokens.radiusSM),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? palette.brandStrong : palette.textTertiary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: selected ? palette.brandStrong : palette.textTertiary,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImmersiveHandle extends StatefulWidget {
  const _ImmersiveHandle({required this.immersive, required this.onTap});

  final bool immersive;
  final VoidCallback onTap;

  @override
  State<_ImmersiveHandle> createState() => _ImmersiveHandleState();
}

class _ImmersiveHandleState extends State<_ImmersiveHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: context.tr('打开沉浸式 Agent 模式'),
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            width: 16,
            child: Center(
              // Only the grip reacts: the previous full-height tinted band
              // flashed whenever the pointer crossed the handle.
              child: AnimatedContainer(
                duration: AppTokens.motionFast,
                curve: Curves.easeOut,
                width: 3,
                height: _hovered ? 44 : 36,
                decoration: BoxDecoration(
                  color: _hovered ? palette.brand : palette.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One row of the "/" menu: a built-in command or an enabled skill.
class _SlashItem {
  const _SlashItem({
    required this.name,
    required this.description,
    required this.icon,
    this.command = false,
    this.tags = const [],
  });

  final String name;
  final String description;
  final IconData icon;
  final bool command;
  final List<String> tags;
}

class _SlashMenu extends StatelessWidget {
  const _SlashMenu({
    required this.items,
    required this.index,
    required this.onHover,
    required this.onPick,
  });

  final List<_SlashItem> items;
  final int index;
  final ValueChanged<int> onHover;
  final ValueChanged<_SlashItem> onPick;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
        child: Text(
          '没有匹配的命令或技能',
          style: theme.textTheme.labelSmall?.copyWith(
            color: palette.textTertiary,
            fontSize: 10,
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
            child: Row(
              children: [
                Icon(
                  Icons.keyboard_command_key_rounded,
                  size: 11,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 5),
                Text(
                  '命令与技能 · ↑↓ 选择 · Enter 执行 · Esc 关闭',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 9.5,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < items.length; i++)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => onHover(i),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(items[i]),
                child: Container(
                  margin: const EdgeInsets.fromLTRB(6, 1, 6, 1),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: i == index
                        ? palette.brandSoft.withValues(alpha: 0.7)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        items[i].icon,
                        size: 13,
                        color: i == index
                            ? palette.brandStrong
                            : palette.textTertiary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '/${items[i].name}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: i == index
                              ? palette.brandStrong
                              : palette.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          items[i].description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.textTertiary,
                            fontSize: 10,
                          ),
                        ),
                      ),
                      if (items[i].tags.contains(SkillTags.agentCreated))
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            'Agent',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.brandStrong,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Ring + percentage of the model's context window, with the exact numbers
/// only on hover so the footer stays quiet.
class _TokenMeter extends StatelessWidget {
  const _TokenMeter({
    required this.usage,
    required this.used,
    required this.contextWindow,
    required this.model,
    required this.conversationTokens,
    required this.usageTotals,
  });

  final AiUsage usage;

  /// Lifetime tokens of the open conversation, so switching conversations no
  /// longer resets the figure to zero.
  final int conversationTokens;

  /// Lifetime usage of the open conversation, including how much of every
  /// request was served from the prompt cache.
  final ConversationUsage usageTotals;

  /// Estimated size of the context the next request would send. Compaction
  /// lowers it immediately, unlike [usage], which is the last measured request.
  final int used;
  final int contextWindow;
  final String model;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final ratio = contextWindow <= 0
        ? 0.0
        : (used / contextWindow).clamp(0.0, 1.0);
    final percent = ratio * 100;
    // One decimal below 10%: on a 1M window a compaction moves the figure by
    // tenths of a point, and rounding to whole percent made it look frozen.
    final label = percent >= 10
        ? '${percent.round()}%'
        : percent >= 0.1
        ? '${percent.toStringAsFixed(1)}%'
        : '<0.1%';
    final color = ratio >= 0.85
        ? palette.danger
        : ratio >= 0.6
        ? palette.warning
        : palette.brand;
    final rate = usageTotals.cacheRate;
    final lastRate = usageTotals.lastRate;
    // While the first run is still in flight there is no recorded row yet; the
    // provider's own figure is close enough for the size, but it has no reuse
    // numbers, so the percentage waits for the first recorded run.
    final lastPrompt = usageTotals.lastPrompt > 0
        ? usageTotals.lastPrompt
        : usage.promptTokens;
    final details = [
      context.tr(
        '上下文 ${Formats.tokens(used)} / ${Formats.tokens(contextWindow)}'
        '（${percent.toStringAsFixed(percent < 10 ? 1 : 0)}%，估算）',
      ),
      if (conversationTokens > 0)
        context.tr('会话累计 ${Formats.tokens(conversationTokens)} tokens'),
      context.tr('缓存命中率 ${rate == null ? '—' : _percentText(rate)}'),
      if (lastPrompt > 0)
        context.tr(
          '上次请求 ${Formats.tokens(lastPrompt)} tokens'
          '${lastRate == null ? '' : '，命中 ${_percentText(lastRate)}'}',
        ),
      if (model.isNotEmpty) context.tr('模型 $model'),
      context.tr('命中率按相邻两次请求共享的前缀计算；新会话首轮没有可比对象，显示 —。'),
      context.tr('上限来自模型声明或「设置 → AI 服务 → 上下文上限」，可在那里改。'),
    ].join('\n');
    return Tooltip(
      message: details,
      waitDuration: const Duration(milliseconds: 350),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CustomPaint(
              painter: _TokenRingPainter(
                ratio: ratio,
                color: color,
                track: palette.border,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
              fontSize: 9.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  static String _percentText(double value) {
    if (value <= 0) return '0%';
    return '${(value * 100).toStringAsFixed(value >= 0.995 ? 0 : 1)}%';
  }
}

/// Progress card shown while a manual compaction runs.
///
/// Compaction is one long model call with no token stream, so the banner shows
/// the phase it is in and a running clock; without it the UI looks frozen for
/// half a minute.
class _CompactionBanner extends StatefulWidget {
  const _CompactionBanner({required this.chat});

  final ChatController chat;

  @override
  State<_CompactionBanner> createState() => _CompactionBannerState();
}

class _CompactionBannerState extends State<_CompactionBanner> {
  Timer? _ticker;
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _elapsed();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _elapsed());
  }

  void _elapsed() {
    final started = widget.chat.compactStartedAt;
    if (!mounted) return;
    final seconds = started == null
        ? 0
        : DateTime.now().difference(started).inSeconds;
    if (seconds != _seconds) setState(() => _seconds = seconds);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final queued = widget.chat.queuedPrompt != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: palette.brandSoft.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.brand.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: palette.brandStrong,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '正在压缩上下文 · ${widget.chat.compactPhase.isEmpty ? '准备中' : widget.chat.compactPhase}'
                  '${_seconds > 0 ? ' · 已用 $_seconds 秒' : ''}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.brandStrong,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  queued ? '压缩完成后会自动发送你刚才的消息' : '压缩期间发送的消息会排队，完成后自动发出',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 9.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Animates the learning rail's slot without remounting the conversation.
///
/// A `Row` paints the rail from a fixed-width child, so animating the child's
/// width would constantly relayout the rail's own prose. Clipping a full-width
/// rail and animating the visible width keeps the rail layout stable while the
/// body gets a smoothly shrinking/expanding viewport.
class _StudyRailReveal extends StatefulWidget {
  const _StudyRailReveal({
    required this.visible,
    required this.width,
    required this.reduceMotion,
    required this.child,
  });

  final bool visible;
  final double width;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_StudyRailReveal> createState() => _StudyRailRevealState();
}

class _StudyRailRevealState extends State<_StudyRailReveal>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 300);

  late final AnimationController _controller;
  late final CurvedAnimation _reveal;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _duration,
      // Do not animate on first paint: the rail should already be in place
      // when the immersive page opens.
      value: widget.visible ? 1 : 0,
    );
    _reveal = CurvedAnimation(
      parent: _controller,
      // The transcript reflows with the rail, so an ease-out curve would
      // snap most of the width change into the first frames. Ease-in-out
      // starts and stops gently in both directions.
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant _StudyRailReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reduceMotion != widget.reduceMotion && widget.reduceMotion) {
      _controller.value = widget.visible ? 1 : 0;
      return;
    }
    if (oldWidget.visible == widget.visible) return;
    if (widget.reduceMotion) {
      _controller.value = widget.visible ? 1 : 0;
    } else {
      _controller.animateTo(widget.visible ? 1 : 0);
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !widget.visible,
      child: ExcludeSemantics(
        excluding: !widget.visible,
        child: AnimatedBuilder(
          animation: _reveal,
          builder: (context, child) {
            return ClipRect(
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: _reveal.value,
                child: SizedBox(
                  width: widget.width,
                  child: FadeTransition(opacity: _reveal, child: child),
                ),
              ),
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

typedef _ModelChoice = ({String providerId, String modelId});

/// The current expert, shown on the title line next to "Cici".
///
/// It has its own anchored menu for the same reason the model line does: the
/// header is narrow, and a small text target is easier to hit than an icon
/// that gives no clue which expert is active.
class _ExpertSwitcher extends StatefulWidget {
  const _ExpertSwitcher({
    required this.chat,
    required this.profiles,
    required this.currentId,
    required this.currentIcon,
    required this.iconFor,
  });

  final ChatController chat;
  final List<AgentProfile> profiles;
  final String currentId;
  final IconData currentIcon;
  final IconData Function(String) iconFor;

  @override
  State<_ExpertSwitcher> createState() => _ExpertSwitcherState();
}

class _ExpertSwitcherState extends State<_ExpertSwitcher> {
  final GlobalKey _anchor = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final profile = widget.profiles.firstWhere(
      (item) => item.id == widget.currentId,
      orElse: () => widget.profiles.first,
    );
    return Tooltip(
      message: context.tr('切换专家'),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: InkWell(
          key: _anchor,
          onTap: widget.chat.streaming ? null : () => _openMenu(context),
          borderRadius: BorderRadius.circular(AppTokens.radiusSM),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.currentIcon, size: 12, color: palette.textTertiary),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    context.tr(profile.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.expand_more_rounded,
                  size: 12,
                  color: palette.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openMenu(BuildContext context) async {
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(
      box.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    final palette = context.palette;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft, bottomRight),
        Offset.zero & overlay.size,
      ),
      // PopupMenu rounds its width to 56px steps; leaving the minimum out lets
      // a short list settle at the narrowest step and a longer expert name
      // push it to the next one automatically.
      constraints: const BoxConstraints(minWidth: 80, maxWidth: 280),
      items: [
        for (final profile in widget.profiles)
          PopupMenuItem<String>(
            value: profile.id,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Icon(
                  widget.iconFor(profile.icon),
                  size: 14,
                  color: profile.id == widget.currentId
                      ? palette.brandStrong
                      : palette.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    profile.name,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                if (profile.id == widget.currentId)
                  Icon(
                    Icons.check_rounded,
                    size: 12,
                    color: palette.brandStrong,
                  ),
              ],
            ),
          ),
      ],
    );
    if (selected != null && selected != widget.currentId) {
      widget.chat.setProfile(selected);
    }
  }
}

/// The model line under the header title.
///
/// Clicking it opens every configured provider's models, grouped by provider,
/// so a user with several Coding Plan keys can switch between them without
/// opening Settings. Picking one makes that provider active and stores the
/// chosen model as its default.
class _ChatModelSwitcher extends StatefulWidget {
  const _ChatModelSwitcher({required this.chat});

  final ChatController chat;

  @override
  State<_ChatModelSwitcher> createState() => _ChatModelSwitcherState();
}

class _ChatModelSwitcherState extends State<_ChatModelSwitcher> {
  /// The tappable line, used to place the menu directly under it.
  final GlobalKey _anchor = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final settings = AppScope.servicesOf(context).settings.settings;
    final active = settings.activeProvider;
    final providers = settings.providers
        .where((provider) => provider.isConfigured)
        .toList();
    final modelLabel = active == null || active.defaultModel.trim().isEmpty
        ? context.tr('未配置模型')
        : active.modelInfo(active.defaultModel)?.label ?? active.defaultModel;
    final style = theme.textTheme.labelSmall?.copyWith(
      color: palette.textTertiary,
      fontSize: 10,
    );
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            modelLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style?.copyWith(
              color: active == null ? palette.danger : palette.textSecondary,
              fontWeight: FontWeight.w600,
              fontSize: 10.5,
            ),
          ),
        ),
        if (providers.isNotEmpty)
          Icon(
            Icons.expand_more_rounded,
            size: 13,
            color: palette.textTertiary,
          ),
      ],
    );
    if (providers.isEmpty) return label;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: InkWell(
        key: _anchor,
        onTap: widget.chat.streaming
            ? null
            : () => _openMenu(context, providers, active),
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 1),
          child: label,
        ),
      ),
    );
  }

  Future<void> _openMenu(
    BuildContext context,
    List<AiProviderConfig> providers,
    AiProviderConfig? active,
  ) async {
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(
      box.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    final choice = await showMenu<_ModelChoice>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft, bottomRight),
        Offset.zero & overlay.size,
      ),
      constraints: const BoxConstraints(minWidth: 260, maxWidth: 360),
      items: _items(context, providers, active),
    );
    if (choice == null || !mounted) return;
    await _apply(context, choice);
  }

  List<PopupMenuEntry<_ModelChoice>> _items(
    BuildContext context,
    List<AiProviderConfig> providers,
    AiProviderConfig? active,
  ) {
    final entries = <PopupMenuEntry<_ModelChoice>>[];
    for (final provider in providers) {
      if (entries.isNotEmpty) {
        entries.add(const PopupMenuDivider(height: 7));
      }
      entries.add(
        PopupMenuItem<_ModelChoice>(
          enabled: false,
          height: 28,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  provider.name,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (provider.id == active?.id)
                Text(
                  context.tr('当前'),
                  style: TextStyle(
                    fontSize: 9,
                    color: context.palette.brandStrong,
                  ),
                ),
            ],
          ),
        ),
      );
      for (final model in _modelsFor(provider)) {
        final selected =
            provider.id == active?.id &&
            model.id == active?.defaultModel.trim();
        entries.add(
          PopupMenuItem<_ModelChoice>(
            height: 46,
            value: (providerId: provider.id, modelId: model.id),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: context.palette.brandStrong,
                        )
                      : null,
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (model.label != model.id)
                        Text(
                          model.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 9.5,
                            color: context.palette.textTertiary,
                          ),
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
    return entries;
  }

  List<AiModelInfo> _modelsFor(AiProviderConfig provider) {
    final models = [...provider.models];
    final current = provider.defaultModel.trim();
    if (current.isNotEmpty && !models.any((model) => model.id == current)) {
      models.insert(
        0,
        AiModelInfo(id: current, contextWindow: provider.contextWindow),
      );
    }
    return models;
  }

  Future<void> _apply(BuildContext context, _ModelChoice choice) async {
    final store = AppScope.servicesOf(context).settings;
    final provider = store.settings.providers.firstWhere(
      (item) => item.id == choice.providerId,
      orElse: () => store.settings.providers.first,
    );
    if (store.settings.activeProviderId != provider.id) {
      await store.setActiveProvider(provider.id);
    }
    if (provider.defaultModel != choice.modelId) {
      await store.upsertProvider(
        provider.copyWith(defaultModel: choice.modelId),
      );
    }
  }
}

class _TokenRingPainter extends CustomPainter {
  const _TokenRingPainter({
    required this.ratio,
    required this.color,
    required this.track,
  });

  final double ratio;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 2) / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = track;
    canvas.drawCircle(center, radius, trackPaint);
    if (ratio <= 0) return;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * ratio,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(_TokenRingPainter oldDelegate) =>
      oldDelegate.ratio != ratio ||
      oldDelegate.color != color ||
      oldDelegate.track != track;
}
