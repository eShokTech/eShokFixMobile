import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class AnimatedSelectOption<T> {
  const AnimatedSelectOption(this.value, this.label);
  final T value;
  final String label;
}

/// Reusable Material 3 selector with an anchored, animated menu.
class AnimatedSelectField<T> extends StatefulWidget {
  const AnimatedSelectField({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.hint = 'Seleccionar',
    this.enabled = true,
  });

  final T? value;
  final List<AnimatedSelectOption<T>> options;
  final ValueChanged<T> onChanged;
  final String? label;
  final String hint;
  final bool enabled;

  @override
  State<AnimatedSelectField<T>> createState() => _AnimatedSelectFieldState<T>();
}

class _AnimatedSelectFieldState<T> extends State<AnimatedSelectField<T>> {
  final MenuController _controller = MenuController();

  String get _selectedLabel {
    for (final option in widget.options) {
      if (option.value == widget.value) return option.label;
    }
    return widget.hint;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => MenuAnchor(
      controller: _controller,
      alignmentOffset: const Offset(0, 7),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Theme.of(context).colorScheme.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(13),
        shadowColor: WidgetStatePropertyAll(Theme.of(context).colorScheme.shadow.withValues(alpha: .28)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(17),
          side: BorderSide(color: Theme.of(context).dividerColor),
        )),
      ),
      menuChildren: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: constraints.maxWidth,
            maxWidth: constraints.maxWidth,
            maxHeight: 310,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: widget.options.map((option) {
                final selected = option.value == widget.value;
                return MenuItemButton(
                  onPressed: widget.enabled ? () {
                    widget.onChanged(option.value);
                    _controller.close();
                  } : null,
                  style: ButtonStyle(
                    minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
                    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 15)),
                    foregroundColor: WidgetStatePropertyAll(selected ? Theme.of(context).colorScheme.secondary : Theme.of(context).colorScheme.onSurface),
                    backgroundColor: WidgetStatePropertyAll(
                      selected ? Theme.of(context).colorScheme.secondaryContainer : Colors.transparent,
                    ),
                    shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    )),
                  ),
                  child: Row(children: [
                    Expanded(child: Text(option.label,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w600))),
                    if (selected) Icon(Icons.check_rounded, size: 18, color: Theme.of(context).colorScheme.secondary),
                  ]),
                );
              }).toList(),
            ),
          ),
        ),
      ],
      builder: (context, controller, child) => InkWell(
        onTap: widget.enabled ? () => controller.isOpen ? controller.close() : controller.open() : null,
        borderRadius: BorderRadius.circular(15),
        child: InputDecorator(
          isFocused: controller.isOpen,
          isEmpty: widget.value == null,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.value == null ? widget.hint : null,
            enabled: widget.enabled,
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 5),
              child: AnimatedRotation(
                turns: controller.isOpen ? .5 : 0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: const Icon(Icons.keyboard_arrow_down_rounded, size: 23),
              ),
            ),
          ),
          child: Text(
            widget.value == null ? '' : _selectedLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    ),
  );
}
