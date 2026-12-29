import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A column that never leaves a sliver at the bottom edge of the screen. The
/// first child is laid out as it comes; a later one that [fold] (the height on
/// screen) would cut with less than [peek] of it showing starts at [fold].
class FoldColumn extends MultiChildRenderObjectWidget {
  final double fold, peek;
  const FoldColumn({
    super.key,
    required this.fold,
    this.peek = double.infinity,
    required super.children,
  });

  @override
  RenderFoldColumn createRenderObject(BuildContext context) =>
      RenderFoldColumn(fold, peek);

  @override
  void updateRenderObject(BuildContext context, RenderFoldColumn renderObject) {
    renderObject
      ..fold = fold
      ..peek = peek;
  }
}

class _FoldData extends ContainerBoxParentData<RenderBox> {}

class RenderFoldColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FoldData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FoldData> {
  RenderFoldColumn(this._fold, this._peek);

  double _fold, _peek;
  set fold(double v) {
    if (v == _fold) return;
    _fold = v;
    markNeedsLayout();
  }

  set peek(double v) {
    if (v == _peek) return;
    _peek = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! _FoldData) child.parentData = _FoldData();
  }

  @override
  void performLayout() {
    final each = BoxConstraints.tightFor(width: constraints.maxWidth);
    var y = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(each, parentUsesSize: true);
      final h = child.size.height;
      final cut = child != firstChild && y < _fold && y + h > _fold;
      if (cut && _fold - y < _peek) y = _fold;
      (child.parentData! as _FoldData).offset = Offset(0, y);
      y += h;
    }
    size = constraints.constrain(Size(constraints.maxWidth, y));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
