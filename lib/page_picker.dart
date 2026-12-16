import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'page_links.dart';

/// The keyboard stays in the editor or filter while arrows change the result.
class PageChoices extends StatefulWidget {
  final List<String> paths;
  final ValueChanged<String> choose;
  final VoidCallback dismiss;
  final bool compact;
  const PageChoices({
    super.key,
    required this.paths,
    required this.choose,
    required this.dismiss,
    this.compact = false,
  });

  @override
  State<PageChoices> createState() => PageChoicesState();
}

class PageChoicesState extends State<PageChoices> {
  final scroll = ScrollController();
  int selected = 0;
  double get height => widget.compact ? 46 : 58;

  @override
  void didUpdateWidget(PageChoices oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.paths, widget.paths)) {
      selected = 0;
      if (scroll.hasClients && scroll.offset != 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && scroll.hasClients) scroll.jumpTo(0);
        });
      }
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void accept() {
    if (widget.paths.isNotEmpty) widget.choose(widget.paths[selected]);
  }

  KeyEventResult handle(KeyEvent event) {
    if (event is KeyUpEvent ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.dismiss();
      return KeyEventResult.handled;
    }
    final count = widget.paths.length;
    if (count == 0) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      if (event is KeyDownEvent) accept();
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowUp &&
        key != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    setState(
      () => selected =
          (selected + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) % count,
    );
    if (scroll.hasClients) {
      final top = selected * height;
      final floor = top + height - scroll.position.viewportDimension;
      if (top < scroll.offset) {
        scroll.jumpTo(top);
      } else if (floor > scroll.offset) {
        scroll.jumpTo(floor.clamp(0.0, scroll.position.maxScrollExtent));
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Row(
        children: [
          Expanded(
            child: widget.paths.isEmpty
                ? const Center(
                    child: Text(
                      'Страницы не найдены',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                : Scrollbar(
                    controller: scroll,
                    child: ListView.builder(
                      controller: scroll,
                      itemCount: widget.paths.length,
                      itemExtent: height,
                      padding: EdgeInsets.zero,
                      itemBuilder: (ctx, i) {
                        final path = widget.paths[i];
                        return Material(
                          color: i == selected
                              ? theme.colorScheme.secondaryContainer
                              : Colors.transparent,
                          child: InkWell(
                            onTap: () => widget.choose(path),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.description_outlined,
                                    size: 18,
                                    color: theme.colorScheme.primary,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            pageName(path),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleSmall,
                                          ),
                                        ),
                                        Flexible(
                                          child: Text(
                                            path,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (i == selected)
                                    const Icon(Icons.keyboard_return, size: 16),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
          if (widget.compact)
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: widget.dismiss,
              tooltip: 'Скрыть подсказки',
            ),
        ],
      ),
    );
  }
}

class LinkDialog extends StatefulWidget {
  final List<String> pages;
  final String source, initial;
  const LinkDialog({
    super.key,
    required this.pages,
    required this.source,
    this.initial = '',
  });
  @override
  State<LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<LinkDialog> {
  final choices = GlobalKey<PageChoicesState>();
  late final query = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paths = matchPages(widget.pages, widget.source, query.text);
    void cancel() => Navigator.of(context).pop();
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) =>
            choices.currentState?.handle(event) ?? KeyEventResult.ignored,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 440),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        autofocus: true,
                        controller: query,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => choices.currentState?.accept(),
                        decoration: InputDecoration(
                          hintText: 'Название или папка',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: query.text.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () => setState(query.clear),
                                  icon: const Icon(Icons.clear),
                                  tooltip: 'Очистить поиск',
                                ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: cancel,
                      tooltip: 'Отмена',
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: PageChoices(
                  key: choices,
                  paths: paths,
                  choose: (path) => Navigator.pop(context, path),
                  dismiss: cancel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
