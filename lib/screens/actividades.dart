import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/notification_service.dart';

class ActividadesScreen extends StatefulWidget {
  final List<dynamic> activities;
  final String screenTitle;
  final String? activityDocId;
  final String? userId;

  const ActividadesScreen({
    super.key,
    required this.activities,
    required this.screenTitle,
    this.activityDocId,
    this.userId,
  });

  @override
  State<ActividadesScreen> createState() => _ActividadesScreenState();
}

class _ActividadesScreenState extends State<ActividadesScreen> {
  final Map<String, int> _choiceAnswers = {};
  final Map<String, TextEditingController> _textCtrls = {};
  final Map<String, bool> _isCorrect = {};
  final Set<int> _completedActivities = {};
  int? _expandedIndex;
  bool _completionHandled = false;

  TextEditingController _ctrlForKey(String key) =>
      _textCtrls.putIfAbsent(key, () => TextEditingController());

  @override
  void dispose() {
    for (final c in _textCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _normalize(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  bool _validateTextAnswer({
    required String userInput,
    List<dynamic>? acceptable,
    String? pattern,
  }) {
    final u = _normalize(userInput);
    if (pattern != null && pattern.trim().isNotEmpty) {
      try {
        final re = RegExp(pattern, caseSensitive: false);
        if (re.hasMatch(userInput)) return true;
      } catch (_) {}
    }
    if (acceptable != null && acceptable.isNotEmpty) {
      for (final a in acceptable) {
        if (a == null) continue;
        if (_normalize(a.toString()) == u) return true;
      }
    }
    return false;
  }

  bool _isActivityUnlocked(int aIndex) {
    if (aIndex == 0) return true;
    return _completedActivities.contains(aIndex - 1);
  }

  void _toggleExpansion(int aIndex) {
    if (!_isActivityUnlocked(aIndex)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Completa la actividad anterior para continuar.'),
        ),
      );
      return;
    }
    setState(() => _expandedIndex = (_expandedIndex == aIndex) ? null : aIndex);
  }

  void _handleAllActivitiesCompleted() {
    if (_completionHandled) return;
    _completionHandled = true;
    _showCompletionDialog();
  }

  Future<void> _deleteActivityFromCloud() async {
    final docId = widget.activityDocId;
    final userId = widget.userId ?? FirebaseAuth.instance.currentUser?.uid;
    if (docId == null || userId == null) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .collection('activities')
          .doc(docId)
          .delete();
      await NotificationService.instance.cancelActivityReminder(docId);
    } catch (e) {
      debugPrint('No se pudo eliminar la actividad: $e');
    }
  }

  Future<void> _showCompletionDialog() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/images/estudia.png',
                height: 80,
              ),
              const SizedBox(height: 12),
              const Text(
                'ACTIVIDAD COMPLETADA',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/images/gato.jpg',
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '¡Excelente trabajo! Sigue avanzando con tu aprendizaje.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[700]),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () async {
                    await _deleteActivityFromCloud();
                    if (!mounted) return;
                    Navigator.of(context, rootNavigator: true).pop();
                  },
                  child: const Text('Continuar'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmActivity(int aIndex) {
    final activities = widget.activities;
    if (aIndex < 0 || aIndex >= activities.length) return;
    final act = (activities[aIndex] as Map).cast<String, dynamic>();
    final questions = (act['questions'] as List<dynamic>? ?? []).cast<Map>();

    bool allCorrect = true;

    for (int qIndex = 0; qIndex < questions.length; qIndex++) {
      final mq = questions[qIndex].cast<String, dynamic>();
      final key = '$aIndex-$qIndex';
      final type =
          (mq['type'] ??
                  ((mq['choices'] is List && (mq['choices'] as List).isNotEmpty)
                      ? 'choice'
                      : 'text'))
              .toString();

      bool ok = false;
      if (type == 'choice') {
        final int? sel = _choiceAnswers[key];
        final int? correct = (mq['correct_index'] is int)
            ? mq['correct_index'] as int
            : null;
        ok = (sel != null && correct != null && sel == correct);
      } else {
        final ctrl = _ctrlForKey(key);
        final acceptable = (mq['acceptable_answers'] as List?) ?? const [];
        final pattern = (mq['answer_pattern'] as String?);
        ok = _validateTextAnswer(
          userInput: ctrl.text,
          acceptable: acceptable,
          pattern: pattern,
        );
      }

      _isCorrect[key] = ok;
      if (!ok) allCorrect = false;
    }

    setState(() {});

    if (allCorrect) {
      _completedActivities.add(aIndex);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('¡Actividad ${aIndex + 1} completada!')),
      );
      if (aIndex + 1 < activities.length) {
        setState(() => _expandedIndex = aIndex + 1);
      } else {
        _handleAllActivitiesCompleted();
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Algunas respuestas son incorrectas. Intenta de nuevo.',
          ),
        ),
      );
    }
  }

  Widget _statusIconFor(String key) {
    if (_isCorrect.containsKey(key)) {
      final ok = _isCorrect[key] == true;
      return Icon(
        ok ? Icons.check_circle : Icons.cancel,
        size: 18,
        color: ok ? Colors.green : Colors.red,
      );
    }
    return const Icon(Icons.help_outline, size: 18, color: Colors.grey);
  }

  Widget _activityBadge(int aIndex) {
    if (_completedActivities.contains(aIndex)) {
      return const Chip(
        label: Text('Completada'),
        avatar: Icon(Icons.check, size: 16),
        backgroundColor: Color(0xFFE6F4EA),
      );
    }
    if (_isActivityUnlocked(aIndex)) {
      return const Chip(
        label: Text('En curso'),
        avatar: Icon(Icons.lock_open, size: 16),
      );
    }
    return const Chip(
      label: Text('Bloqueada'),
      avatar: Icon(Icons.lock, size: 16),
      backgroundColor: Color(0xFFFFEFEF),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activities = widget.activities;

      return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            Navigator.pushNamedAndRemoveUntil(context, '/menu', (route) => false);
          },
        ),
        title: Text(
          widget.screenTitle.isNotEmpty ? widget.screenTitle : 'Actividades',
        ),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: activities.length,
        itemBuilder: (context, aIndex) {
          final act = (activities[aIndex] as Map).cast<String, dynamic>();
          final title = (act['title'] ?? 'Actividad ${aIndex + 1}').toString();
          final questions = (act['questions'] as List<dynamic>? ?? [])
              .cast<Map>();
          final canvas = (act['canvas'] as Map<String, dynamic>?) ?? {};

          final unlocked = _isActivityUnlocked(aIndex);
          final expanded = _expandedIndex == aIndex;

          return Card(
            margin: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                ListTile(
                  onTap: () => _toggleExpansion(aIndex),
                  title: Text(title),
                  subtitle: canvas['instructions'] != null
                      ? Text(
                          (canvas['instructions'] as String).trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        )
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _activityBadge(aIndex),
                      const SizedBox(width: 8),
                      Icon(expanded ? Icons.expand_less : Icons.expand_more),
                    ],
                  ),
                ),
                AnimatedCrossFade(
                  firstChild: const SizedBox.shrink(),
                  secondChild: IgnorePointer(
                    ignoring: !unlocked,
                    child: Opacity(
                      opacity: unlocked ? 1 : 0.5,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (canvas.isNotEmpty &&
                                canvas['instructions'] != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Canvas:',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 6),
                              Text(canvas['instructions'] as String),
                              if (canvas['hints'] is List &&
                                  (canvas['hints'] as List).isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Tips: ${(canvas['hints'] as List).join(" · ")}',
                                ),
                              ],
                              const SizedBox(height: 12),
                            ],
                            Text(
                              'Preguntas:',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 8),
                            ...List.generate(questions.length, (qIndex) {
                              final mq = questions[qIndex]
                                  .cast<String, dynamic>();
                              final qText = (mq['question'] ?? 'Pregunta')
                                  .toString();
                              final type =
                                  (mq['type'] ??
                                          ((mq['choices'] is List &&
                                                  (mq['choices'] as List)
                                                      .isNotEmpty)
                                              ? 'choice'
                                              : 'text'))
                                      .toString();
                              final key = '$aIndex-$qIndex';

                              Widget input;
                              if (type == 'choice') {
                                final choices =
                                    (mq['choices'] as List?)?.cast<dynamic>() ??
                                    [];
                                final groupVal = _choiceAnswers[key];
                                input = Column(
                                  children: List.generate(choices.length, (i) {
                                    final label = choices[i].toString();
                                    return RadioListTile<int>(
                                      dense: true,
                                      title: Text(label),
                                      value: i,
                                      groupValue: groupVal,
                                      onChanged: (v) => setState(
                                        () => _choiceAnswers[key] = v!,
                                      ),
                                    );
                                  }),
                                );
                              } else {
                                final hint =
                                    (mq['placeholder'] ??
                                            'Escribe tu respuesta')
                                        .toString();
                                final ctrl = _ctrlForKey(key);
                                input = TextField(
                                  controller: ctrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Respuesta',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ).copyWith(hintText: hint),
                                );
                              }

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 14.0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        _statusIconFor(key),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            qText,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    input,
                                    if (mq['explanation'] != null) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        'Explicación: ${mq['explanation']}',
                                        style: TextStyle(
                                          color: Colors.grey[700],
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            }),
                            Align(
                              alignment: Alignment.centerRight,
                              child: ElevatedButton.icon(
                                onPressed: () => _confirmActivity(aIndex),
                                icon: const Icon(Icons.check),
                                label: const Text('Confirmar respuestas ✅'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  crossFadeState: expanded
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  duration: const Duration(milliseconds: 200),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

