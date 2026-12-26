import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

Future<String?> showElangCaptchaDialog(
  BuildContext context, {
  required Uint8List imageBytes,
  required String subtitle,
}) {
  return showCupertinoDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ElangCaptchaDialog(
      imageBytes: imageBytes,
      subtitle: subtitle,
    ),
  );
}

class _ElangCaptchaDialog extends StatefulWidget {
  const _ElangCaptchaDialog({
    required this.imageBytes,
    required this.subtitle,
  });

  final Uint8List imageBytes;
  final String subtitle;

  @override
  State<_ElangCaptchaDialog> createState() => _ElangCaptchaDialogState();
}

class _ElangCaptchaDialogState extends State<_ElangCaptchaDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _controller.text.trim();
    if (code.isEmpty) return;
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoAlertDialog(
      title: const Text('输入图形验证码'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: CupertinoColors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: CupertinoColors.separator.resolveFrom(context),
                width: 0.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.memory(
              widget.imageBytes,
              width: 200,
              height: 100,
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.subtitle,
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
          const SizedBox(height: 8),
          CupertinoTextField(
            controller: _controller,
            focusNode: _focus,
            autofocus: true,
            keyboardType: TextInputType.number,
            placeholder: '输入 4 位数字',
            maxLength: 4,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, letterSpacing: 4),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消练习'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: _submit,
          child: const Text('确定'),
        ),
      ],
    );
  }
}
