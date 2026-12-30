import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

final plugin = FlutterLocalNotificationsPlugin();
AndroidFlutterLocalNotificationsPlugin? get android => plugin
    .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  await plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: Locale('ar'),
    supportedLocales: [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: HomePage(),
  ));
}

class Note {
  Note(this.id, this.title, this.body, this.time);
  final int id;
  String title, body;
  DateTime? time;
  Map<String, dynamic> toJson() =>
      {'id': id, 'title': title, 'body': body, 'time': time?.toIso8601String()};
  static Note fromJson(Map<String, dynamic> j) => Note(j['id'], j['title'],
      j['body'], j['time'] == null ? null : DateTime.parse(j['time']));
}

Future<void> schedule(Note n) async {
  await plugin.cancel(n.id);
  if (n.time == null || !n.time!.isAfter(DateTime.now())) return;
  await android?.requestNotificationsPermission();
  var exact = await android?.canScheduleExactNotifications() ?? false;
  if (!exact) {
    await android?.requestExactAlarmsPermission();
    exact = await android?.canScheduleExactNotifications() ?? false;
  }
  await plugin.zonedSchedule(
    n.id,
    n.title,
    n.body,
    tz.TZDateTime.from(n.time!, tz.UTC),
    const NotificationDetails(
        android: AndroidNotificationDetails('reminders', 'التذكيرات',
            importance: Importance.max, priority: Priority.high)),
    androidScheduleMode: exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle,
    uiLocalNotificationDateInterpretation:
        UILocalNotificationDateInterpretation.absoluteTime,
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomeState();
}

class _HomeState extends State<HomePage> {
  List<Note> notes = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final list = jsonDecode(p.getString('notes') ?? '[]') as List;
    setState(() => notes = list.map((e) => Note.fromJson(e)).toList());
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('notes', jsonEncode(notes.map((n) => n.toJson()).toList()));
  }

  String format(DateTime t) {
    final l = MaterialLocalizations.of(context);
    return '${l.formatMediumDate(t)}  ${l.formatTimeOfDay(TimeOfDay.fromDateTime(t))}';
  }

  Future<void> edit([Note? old]) async {
    final result = await Navigator.push<Note>(
        context, MaterialPageRoute(builder: (_) => EditPage(old, format)));
    if (result == null) return;
    setState(() {
      notes.removeWhere((n) => n.id == result.id);
      notes.insert(0, result);
    });
    await save();
    await schedule(result);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ملاحظاتي')),
        floatingActionButton: FloatingActionButton(
            onPressed: edit, child: const Icon(Icons.add)),
        body: notes.isEmpty
            ? const Center(child: Text('دوس + واكتب أول ملاحظة'))
            : ListView(children: [
                for (final n in notes)
                  Dismissible(
                    key: ValueKey(n.id),
                    background: Container(color: Colors.red),
                    onDismissed: (_) {
                      setState(() => notes.remove(n));
                      plugin.cancel(n.id);
                      save();
                    },
                    child: ListTile(
                      title: Text(n.title),
                      subtitle: Text(n.time == null ? n.body : format(n.time!)),
                      onTap: () => edit(n),
                    ),
                  ),
              ]),
      );
}

class EditPage extends StatefulWidget {
  const EditPage(this.note, this.format, {super.key});
  final Note? note;
  final String Function(DateTime) format;
  @override
  State<EditPage> createState() => _EditState();
}

class _EditState extends State<EditPage> {
  late final title = TextEditingController(text: widget.note?.title);
  late final body = TextEditingController(text: widget.note?.body);
  late DateTime? time = widget.note?.time;

  Future<void> pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: time != null && time!.isAfter(now) ? time! : now,
        firstDate: now,
        lastDate: DateTime(now.year + 5));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (t == null || !mounted) return;
    final picked = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (!picked.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('اختار ميعاد لسه مجاش')));
      return;
    }
    setState(() => time = picked);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ملاحظة'), actions: [
          TextButton(
            onPressed: () => Navigator.pop(
                context,
                Note(
                    widget.note?.id ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
                    title.text.trim().isEmpty ? 'بدون عنوان' : title.text.trim(),
                    body.text,
                    time)),
            child: const Text('حفظ'),
          )
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: title, decoration: const InputDecoration(labelText: 'العنوان')),
          TextField(controller: body, maxLines: 6, decoration: const InputDecoration(labelText: 'التفاصيل')),
          const SizedBox(height: 16),
          OutlinedButton.icon(
              onPressed: pick,
              icon: const Icon(Icons.alarm),
              label: Text(time == null ? 'حدد ميعاد التذكير' : widget.format(time!))),
          if (time != null)
            TextButton(
                onPressed: () => setState(() => time = null),
                child: const Text('إلغاء التذكير')),
        ]),
      );
}
