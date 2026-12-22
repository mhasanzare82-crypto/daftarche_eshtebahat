import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import '../models/note.dart';

class ThemeManagerResult {
  final List<NoteTheme> themes;
  final List<String> randomThemeNames;
  final List<int> textColorPalette;
  final String appFontFamily;
  final String appThemeName;
  final bool showSmartQuoteCard;
  final bool previousTitlePickerEnabled;
  final String? backgroundImagePath;
  final double backgroundImageOpacity;
  const ThemeManagerResult(this.themes, this.randomThemeNames, this.textColorPalette, this.appFontFamily, this.appThemeName, this.showSmartQuoteCard, this.previousTitlePickerEnabled, this.backgroundImagePath, this.backgroundImageOpacity);
}

class ThemeManagerPage extends StatefulWidget {
  final List<NoteTheme> initialThemes;
  final List<String> customFonts;
  final List<String> initialRandomThemeNames;
  final List<int> initialTextColorPalette;
  final String initialAppFontFamily;
  final String initialAppThemeName;
  final bool initialShowSmartQuoteCard;
  final bool initialPreviousTitlePickerEnabled;
  final String? initialBackgroundImagePath;
  final double initialBackgroundImageOpacity;
  final Future<List<String>> Function()? onAddCustomFont;
  const ThemeManagerPage({
    super.key,
    required this.initialThemes,
    this.customFonts = const [],
    this.initialRandomThemeNames = const [],
    this.initialTextColorPalette = const [],
    this.initialAppFontFamily = 'sans-serif',
    this.initialAppThemeName = 'دودی',
    this.initialShowSmartQuoteCard = true,
    this.initialPreviousTitlePickerEnabled = true,
    this.initialBackgroundImagePath,
    this.initialBackgroundImageOpacity = 35,
    this.onAddCustomFont,
  });
  @override
  State<ThemeManagerPage> createState() => _ThemeManagerPageState();
}

class _ThemeManagerPageState extends State<ThemeManagerPage> {
  late List<NoteTheme> palette;
  late List<String> fonts;
  late List<int> textColorPalette;
  late String appFontFamily;
  late String appThemeName;
  late bool showSmartQuoteCard;
  late bool previousTitlePickerEnabled;
  String? backgroundImagePath;
  late double backgroundImageOpacity;
  bool pickingBackgroundImage = false;
  double hue = 220, saturation = .06, brightness = .78;
  bool addingFonts = false;
  static const builtInFonts = ['Estedad'];

  @override
  void initState() {
    super.initState();
    palette = [...widget.initialThemes];
    fonts = {...builtInFonts, ...widget.customFonts}.toList();
    textColorPalette = [...widget.initialTextColorPalette];
    appFontFamily = widget.initialAppFontFamily;
    appThemeName = widget.initialAppThemeName;
    showSmartQuoteCard = widget.initialShowSmartQuoteCard;
    previousTitlePickerEnabled = widget.initialPreviousTitlePickerEnabled;
    backgroundImagePath = widget.initialBackgroundImagePath;
    backgroundImageOpacity = widget.initialBackgroundImageOpacity.clamp(0.0, 100.0).toDouble();
  }

  Color get selectedColor => HSVColor.fromAHSV(1, hue, saturation, brightness).toColor();
  Color readableText(Color c) => c.computeLuminance() > .42 ? const Color(0xFF211D27) : Colors.white;

  Future<void> addFonts() async {
    if (widget.onAddCustomFont == null || addingFonts) return;
    setState(() => addingFonts = true);
    try {
      final updated = await widget.onAddCustomFont!();
      if (mounted) setState(() => fonts = {...builtInFonts, ...updated}.toList());
    } finally {
      if (mounted) setState(() => addingFonts = false);
    }
  }


  Future<void> pickAppBackgroundImage() async {
    if (pickingBackgroundImage) return;
    setState(() => pickingBackgroundImage = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
      );
      if (picked == null) return;
      final documents = await getApplicationDocumentsDirectory();
      final directory = Directory('${documents.path}/app_background');
      if (!await directory.exists()) await directory.create(recursive: true);
      final extension = picked.name.contains('.')
          ? picked.name.split('.').last.toLowerCase()
          : 'jpg';
      final safeExtension = RegExp(r'^[a-z0-9]{2,5}$').hasMatch(extension)
          ? extension
          : 'jpg';
      final destination = File(
        '${directory.path}/background_${DateTime.now().microsecondsSinceEpoch}.$safeExtension',
      );
      await File(picked.path).copy(destination.path);
      if (mounted) setState(() => backgroundImagePath = destination.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('انتخاب تصویر انجام نشد: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => pickingBackgroundImage = false);
    }
  }

  void clearAppBackgroundImage() => setState(() => backgroundImagePath = null);

  void addSelectedBackgroundColor() {
    final color = selectedColor;
    final value = color.toARGB32();
    if (palette.any((item) => item.backgroundColor == value)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('این رنگ قبلاً در پالت پس‌زمینه اضافه شده است.')));
      return;
    }
    setState(() => palette.add(NoteTheme('رنگ ${palette.length + 1}', value, readableText(color).toARGB32(), 'sans-serif')));
  }

  void addSelectedTextColor() {
    final value = selectedColor.toARGB32();
    if (textColorPalette.contains(value)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('این رنگ قبلاً در پالت رنگ متن اضافه شده است.')));
      return;
    }
    setState(() => textColorPalette.add(value));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('مدیریت تم‌ها', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        leading: IconButton(
          tooltip: 'بازگشت',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: ListView(padding: const EdgeInsets.all(16), children: [
            _sectionTitle('۱. فونت‌ها', Icons.font_download_outlined),
            const SizedBox(height: 6),
            const Text('فونت پیش‌فرض برنامه استعداد (Estedad) است. در صورت نیاز می‌توانی فونت دلخواه خودت را هم اضافه کنی.', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: addingFonts ? null : addFonts,
              icon: addingFonts ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload_file_outlined),
              label: Text(addingFonts ? 'در حال افزودن فونت‌ها...' : 'افزودن فونت دلخواه'),
            )),
            const SizedBox(height: 8),
            Wrap(spacing: 7, runSpacing: 7, children: fonts.map((family) => Chip(
              avatar: const Icon(Icons.text_fields, size: 16),
              label: Text('متن نمونه', style: TextStyle(fontFamily: family, fontSize: 13)),
            )).toList()),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 12),
            const Text('فونت نوشته‌های خود برنامه', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 6),
            const Text('این گزینه فونت منوها، دکمه‌ها، عنوان‌ها و نوشته‌های محیط برنامه را تغییر می‌دهد و روی فونت داخل یادداشت‌ها اثری ندارد.', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: fonts.contains(appFontFamily) ? appFontFamily : 'Estedad',
              decoration: const InputDecoration(labelText: 'فونت رابط کاربری', border: OutlineInputBorder()),
              items: fonts.map((family) => DropdownMenuItem<String>(
                value: family,
                child: Text('متن نمونه', style: TextStyle(fontFamily: family)),
              )).toList(),
              onChanged: (value) { if (value != null) setState(() => appFontFamily = value); },
            ),
            const SizedBox(height: 22),
            const Divider(),
            const SizedBox(height: 12),
            _sectionTitle('۲. تم اصلی برنامه', Icons.contrast_outlined),
            const SizedBox(height: 6),
            const Text('ظاهر کلی برنامه، پس‌زمینه صفحه‌ها، نوار بالا و رنگ اجزای رابط کاربری را انتخاب کن. این تنظیم از تم یادداشت‌ها جداست.', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: ['سفید', 'سیاه', 'دودی', 'نقره‌ای'].contains(appThemeName) ? appThemeName : 'دودی',
              decoration: const InputDecoration(labelText: 'تم اصلی برنامه', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'سفید', child: Text('سفید')),
                DropdownMenuItem(value: 'سیاه', child: Text('سیاه')),
                DropdownMenuItem(value: 'دودی', child: Text('دودی')),
                DropdownMenuItem(value: 'نقره‌ای', child: Text('نقره‌ای')),
              ],
              onChanged: (value) { if (value != null) setState(() => appThemeName = value); },
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.format_quote_rounded),
              title: const Text('باکس هوشمند / نقل‌قول'),
              subtitle: const Text('نمایش یا پنهان‌کردن باکس نقل‌قول در صفحه اصلی'),
              value: showSmartQuoteCard,
              onChanged: (value) => setState(() => showSmartQuoteCard = value),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.title_rounded),
              title: const Text('انتخاب و جستجوی عنوان‌های قبلی'),
              subtitle: const Text('فعال‌سازی پیشنهاد و جستجوی خودکار عنوان‌های قبلی هنگام تایپ'),
              value: previousTitlePickerEnabled,
              onChanged: (value) => setState(() => previousTitlePickerEnabled = value),
            ),
            const SizedBox(height: 22),
            const Divider(),
            const SizedBox(height: 12),

            const Divider(),
            const SizedBox(height: 12),
            _sectionTitle('۳. تصویر پس‌زمینه برنامه', Icons.wallpaper_outlined),
            const SizedBox(height: 6),
            const Text(
              'یک تصویر برای پس‌زمینه صفحه اصلی و بخش‌های مختلف برنامه انتخاب کن و میزان نمایان‌بودن آن را تنظیم کن.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 10),
            if (backgroundImagePath != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.file(
                  File(backgroundImagePath!),
                  height: 150,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    height: 100,
                    alignment: Alignment.center,
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: const Text('تصویر ذخیره‌شده در دسترس نیست؛ تصویر دیگری انتخاب کن.'),
                  ),
                ),
              )
            else
              Container(
                height: 100,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.image_outlined, size: 30),
                    SizedBox(height: 6),
                    Text('هنوز تصویری انتخاب نشده است'),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: pickingBackgroundImage ? null : pickAppBackgroundImage,
                  icon: pickingBackgroundImage
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.photo_library_outlined),
                  label: Text(pickingBackgroundImage ? 'در حال انتخاب...' : 'انتخاب تصویر'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: backgroundImagePath == null ? null : clearAppBackgroundImage,
                icon: const Icon(Icons.delete_outline),
                label: const Text('حذف تصویر'),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              const Expanded(
                child: Text('شفافیت تصویر در بخش‌های برنامه', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              ),
              Text('${backgroundImageOpacity.round()}٪', style: const TextStyle(fontWeight: FontWeight.bold)),
            ]),
            Slider(
              value: backgroundImageOpacity,
              min: 0,
              max: 100,
              divisions: 100,
              label: '${backgroundImageOpacity.round()}٪',
              onChanged: backgroundImagePath == null
                  ? null
                  : (value) => setState(() => backgroundImageOpacity = value),
            ),
            const Text(
              'صفر درصد: تصویر پنهان است؛ ۱۰۰ درصد: تصویر با وضوح کامل نمایش داده می‌شود. محتوای کارت‌ها و نوشته‌ها تغییر نمی‌کند.',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
            const SizedBox(height: 18),
            _sectionTitle('۴. انتخاب رنگ', Icons.palette_outlined),
            const SizedBox(height: 8),
            const Text('سه اسلایدر را تنظیم کن و سپس رنگ انتخاب‌شده را به پالت پس‌زمینه یا پالت رنگ متن اضافه کن.', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 12),
            _sliderRow('ته‌رنگ', hue, 0, 360, (v) => setState(() => hue = v), hue.round().toString()),
            _sliderRow('اشباع', saturation, 0, 1, (v) => setState(() => saturation = v), '${(saturation * 100).round()}٪'),
            _sliderRow('روشنایی', brightness, 0, 1, (v) => setState(() => brightness = v), '${(brightness * 100).round()}٪'),
            const SizedBox(height: 10),
            Container(
              height: 54,
              decoration: BoxDecoration(color: selectedColor, borderRadius: BorderRadius.circular(14)),
              alignment: Alignment.center,
              child: Text('پیش‌نمایش رنگ انتخاب‌شده', style: TextStyle(color: readableText(selectedColor), fontWeight: FontWeight.bold)),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: FilledButton.icon(
                onPressed: addSelectedBackgroundColor,
                icon: const Icon(Icons.wallpaper_outlined, size: 18),
                label: const Text('افزودن به پالت پس‌زمینه', textAlign: TextAlign.center),
              )),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(
                onPressed: addSelectedTextColor,
                icon: const Icon(Icons.format_color_text, size: 18),
                label: const Text('افزودن به پالت رنگ متن', textAlign: TextAlign.center),
              )),
            ]),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: Text('پالت رنگ پس‌زمینه (${palette.length})', style: const TextStyle(fontWeight: FontWeight.w600))),
              TextButton.icon(onPressed: palette.isEmpty ? null : () => setState(palette.clear), icon: const Icon(Icons.delete_sweep_outlined, size: 18), label: const Text('پاک‌کردن')),
            ]),
            if (palette.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('هنوز رنگ پس‌زمینه‌ای اضافه نشده است.', textAlign: TextAlign.center))
            else
              Wrap(spacing: 9, runSpacing: 9, children: List.generate(palette.length, (index) {
                final item = palette[index];
                return Tooltip(message: item.name, child: GestureDetector(
                  onLongPress: () => setState(() => palette.removeAt(index)),
                  child: Container(
                    width: 46, height: 46,
                    decoration: BoxDecoration(color: Color(item.backgroundColor), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.black26)),
                    child: Icon(Icons.check, color: Color(item.textColor), size: 19),
                  ),
                ));
              })),
            const SizedBox(height: 8),
            const Text('برای حذف رنگ پس‌زمینه، انگشتت را روی آن نگه دار.', style: TextStyle(fontSize: 11, color: Colors.black54)),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: Text('پالت رنگ متن (${textColorPalette.length})', style: const TextStyle(fontWeight: FontWeight.w600))),
              TextButton.icon(onPressed: textColorPalette.isEmpty ? null : () => setState(textColorPalette.clear), icon: const Icon(Icons.delete_sweep_outlined, size: 18), label: const Text('پاک‌کردن')),
            ]),
            if (textColorPalette.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('هنوز رنگ متنی اضافه نشده است.', textAlign: TextAlign.center))
            else
              Wrap(spacing: 9, runSpacing: 9, children: List.generate(textColorPalette.length, (index) {
                final value = textColorPalette[index];
                return Tooltip(message: '#${value.toRadixString(16).padLeft(8, '0').toUpperCase()}', child: GestureDetector(
                  onLongPress: () => setState(() => textColorPalette.removeAt(index)),
                  child: Container(
                    width: 46, height: 46,
                    decoration: BoxDecoration(color: Color(value), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.black26)),
                    child: Icon(Icons.format_color_text, color: Color(value).computeLuminance() > .42 ? Colors.black : Colors.white, size: 19),
                  ),
                ));
              })),
            const SizedBox(height: 8),
            const Text('برای حذف رنگ متن، انگشتت را روی آن نگه دار.', style: TextStyle(fontSize: 11, color: Colors.black54)),
          ])),
          const Divider(height: 1),
          Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), child: Row(children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
            const Spacer(),
            FilledButton.icon(
              onPressed: () {
                final names = palette.map((item) => item.name).toList();
                Navigator.pop(context, ThemeManagerResult([...palette], names, [...textColorPalette], appFontFamily, appThemeName, showSmartQuoteCard, previousTitlePickerEnabled, backgroundImagePath, backgroundImageOpacity));
              },
              icon: const Icon(Icons.save_outlined),
              label: const Text('ذخیره تنظیمات'),
            ),
          ])),
        ]),
      ),
    ),
  );

  Widget _sectionTitle(String title, IconData icon) => Row(children: [
    Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
    const SizedBox(width: 8),
    Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
  ]);

  Widget _sliderRow(String label, double value, double min, double max, ValueChanged<double> onChanged, String valueText) => Row(children: [
    SizedBox(width: 62, child: Text(label, style: const TextStyle(fontSize: 12))),
    Expanded(child: Slider(value: value, min: min, max: max, onChanged: onChanged)),
    SizedBox(width: 42, child: Text(valueText, textAlign: TextAlign.left, style: const TextStyle(fontSize: 11))),
  ]);
}
