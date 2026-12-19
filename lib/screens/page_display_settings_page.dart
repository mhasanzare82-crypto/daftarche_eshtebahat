import 'package:material_ui/material_ui.dart';

/// Page layout preference only affects presentation; the stored Quill Delta
/// remains untouched so switching modes never rewrites note content.
class PageDisplaySettingsPage extends StatefulWidget {
  final String initialMode;
  const PageDisplaySettingsPage({super.key, required this.initialMode});

  @override
  State<PageDisplaySettingsPage> createState() => _PageDisplaySettingsPageState();
}

class _PageDisplaySettingsPageState extends State<PageDisplaySettingsPage> {
  late String selectedMode;

  @override
  void initState() {
    super.initState();
    selectedMode = widget.initialMode == 'paged' ? 'paged' : 'scroll';
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('تنظیمات صفحه')),
      body: RadioGroup<String>(
        groupValue: selectedMode,
        onChanged: (value) {
          if (value != null) {
            setState(() => selectedMode = value);
          }
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'نحوه نمایش محتوای یادداشت‌ها را انتخاب کن. این انتخاب روی اطلاعات ذخیره‌شده یادداشت‌ها اثری ندارد.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 18),
            _modeTile(
              mode: 'scroll',
              title: 'نمایش اسکرولی',
              subtitle: 'محتوا به‌صورت پیوسته نمایش داده می‌شود و با اسکرول عمودی در آن حرکت می‌کنی.',
              icon: Icons.swap_vert_rounded,
            ),
            const SizedBox(height: 10),
            _modeTile(
              mode: 'paged',
              title: 'نمایش برگه‌ای',
              subtitle: 'محتوا در قالب سطح برگه نمایش داده می‌شود. تصاویر و اجزای تعبیه‌شده به‌صورت یکپارچه باقی می‌مانند.',
              icon: Icons.auto_stories_outlined,
            ),
            const SizedBox(height: 16),
            const Text(
              'در حالت برگه‌ای، تقسیم خودکار و دقیق متن میان چند برگه بر اساس ارتفاع واقعی محتوا هنوز نیازمند تکمیل موتور صفحه‌بندی است؛ این تنظیم فعلاً حالت نمایش برگه را فعال می‌کند و محتوای ذخیره‌شده را تغییر نمی‌دهد.',
              style: TextStyle(fontSize: 12, color: Colors.deepOrange),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, selectedMode),
              icon: const Icon(Icons.save_outlined),
              label: const Text('ذخیره تنظیمات'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _modeTile({
    required String mode,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final selected = selectedMode == mode;
    return Card(
      child: RadioListTile<String>(
        value: mode,
        secondary: Icon(icon),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        selected: selected,
      ),
    );
  }
}
