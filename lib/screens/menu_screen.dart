import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

import '../services/notification_service.dart';
import 'actividades.dart';
//import 'package:url_launcher/url_launcher.dart'; // Importamos para abrir URLs

// Definimos una lista de datos para los logos, sus rutas y URLs
// Esto hace que el cï¿½digo sea mï¿½s limpio y fï¿½cil de mantener.
class SocialIconData {
  final String assetPath;
  final String url;

  SocialIconData(this.assetPath, this.url);
}

class MenuScreen extends StatefulWidget {
  const MenuScreen({super.key});

  @override
  State<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<MenuScreen> {
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  int _selectedIndex = 0;
  User? _user = FirebaseAuth.instance.currentUser;
  bool _isSigningOut = false;
  StreamSubscription<User?>? _authSub;
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedCalendarDay;
  final Set<String> _scheduledReminderIds = <String>{};

  void _onNavTap(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
    });
    if (_isSearching) {
      // focus after the frame so the TextField exists
      Future.delayed(Duration(milliseconds: 50), () {
        if (mounted) _searchFocus.requestFocus();
      });
    } else {
      _searchController.clear();
      if (_searchFocus.hasFocus) _searchFocus.unfocus();
    }
  }

  @override
  void initState() {
    super.initState();
    _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
      setState(() {
        _user = user;
      });
    });
  }

  Future<void> _signOut() async {
    if (_isSigningOut) return;
    setState(() => _isSigningOut = true);
    try {
      await FirebaseAuth.instance.signOut();
      if (!mounted) return;
      Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo cerrar sesiï¿½n. Intenta de nuevo.')),
      );
      setState(() => _isSigningOut = false);
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>>? _userActivitiesStream() {
    final user = _user;
    if (user == null) return null;
    return FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('activities')
        .orderBy('createdAt', descending: true)
        .snapshots();
  }

  Future<void> _deleteActivity(String docId) async {
    final user = _user;
    if (user == null) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('activities')
          .doc(docId)
          .delete();
      await NotificationService.instance.cancelActivityReminder(docId);
      _scheduledReminderIds.remove(docId);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Actividad eliminada.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo eliminar: $e')),
      );
    }
  }
 

  DateTime _normalizeDate(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  DateTime? _extractCreatedAt(Map<String, dynamic> data) {
    final raw = data['createdAt'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (data['createdAtLocal'] is Timestamp) {
      return (data['createdAtLocal'] as Timestamp).toDate();
    }
    return null;
  }

  Widget _buildActivitiesList() {
    final stream = _userActivitiesStream();
    if (stream == null) {
      return const Center(
        child: Text('Inicia sesiï¿½n para guardar y ver tus actividades.'),
      );
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Error al cargar tus actividades.'));
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data?.docs ?? [];
        final query = _searchController.text.trim().toLowerCase();
        final filteredDocs = docs.where((doc) {
          if (query.isEmpty) return true;
          final title = (doc.data()['title'] ?? '').toString().toLowerCase();
          return title.contains(query);
        }).toList();

        if (filteredDocs.isEmpty) {
          return Center(
            child: Text(
              query.isEmpty
                  ? 'Aï¿½n no has creado actividades.'
                  : 'No hay resultados para "$query".',
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          itemCount: filteredDocs.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final doc = filteredDocs[index];
            final data = doc.data();
            final title = (data['title'] ?? 'Tema sin t??tulo').toString();
            final intensity = (data['intensity'] ?? 'media').toString();
            final timestamp = data['createdAt'];
            DateTime? createdAt;
            if (timestamp is Timestamp) {
              createdAt = timestamp.toDate();
            } else if (timestamp is DateTime) {
              createdAt = timestamp;
            } else if (data['createdAtLocal'] is Timestamp) {
              createdAt = (data['createdAtLocal'] as Timestamp).toDate();
            }
            final completedAt = data['completedAt'] as Timestamp?;
            final completed = completedAt != null;
            final activities = (data['activities'] as List<dynamic>? ?? [])
                .map((e) => (e as Map).cast<String, dynamic>())
                .toList();

            final buffer = StringBuffer('Intensidad: $intensity\n')
              ..write('Estado: ${completed ? 'Completada' : 'Pendiente'}');
            if (createdAt != null) {
              buffer.write('\n${createdAt.toLocal().toString().split('.').first}');
            }

            return Card(
              child: ListTile(
                leading: Icon(
                  completed ? Icons.check_circle : Icons.pending_actions,
                  color: completed ? Colors.green : Colors.orange,
                ),
                title: Text(title),
                subtitle: Text(buffer.toString()),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                      onPressed: () => _deleteActivity(doc.id),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ActividadesScreen(
                        activities: activities,
                        screenTitle: title,
                        activityDocId: doc.id,
                        userId: _user?.uid,
                      ),
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildCalendarTab() {
    final stream = _userActivitiesStream();
    if (stream == null) {
      return const Center(child: Text('Inicia sesión para ver tu calendario.'));
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Error al cargar el calendario.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        final events = <DateTime, List<Map<String, dynamic>>>{};
        for (final doc in docs) {
          final data = doc.data();
          final ts = data['createdAt'];
          DateTime createdAt;
          if (ts is Timestamp) {
            createdAt = ts.toDate();
          } else if (ts is DateTime) {
            createdAt = ts;
          } else if (data['createdAtLocal'] is Timestamp) {
            createdAt = (data['createdAtLocal'] as Timestamp).toDate();
          } else {
            createdAt = DateTime.now();
          }
          final date = _normalizeDate(createdAt);
          final entry = {
            'title': (data['title'] ?? 'Tema sin título').toString(),
            'intensity': (data['intensity'] ?? 'media').toString(),
            'completed': data['completedAt'] != null,
            'docId': doc.id,
            'activities': (data['activities'] as List<dynamic>? ?? [])
                .map((e) => (e as Map).cast<String, dynamic>())
                .toList(),
          };
          events.putIfAbsent(date, () => <Map<String, dynamic>>[]).add(entry);
        }

        final selectedDay = _selectedCalendarDay ?? _normalizeDate(DateTime.now());
        final selectedEvents = events[_normalizeDate(selectedDay)] ?? [];

        return Column(
          children: [
            TableCalendar(
              firstDay: DateTime.utc(2020, 1, 1),
              lastDay: DateTime.utc(2100, 12, 31),
              focusedDay: _focusedDay,
              locale: 'es_ES',
              selectedDayPredicate: (day) => isSameDay(_selectedCalendarDay, day),
              onDaySelected: (selectedDay, focusedDay) {
                setState(() {
                  _selectedCalendarDay = selectedDay;
                  _focusedDay = focusedDay;
                });
              },
              eventLoader: (day) => events[_normalizeDate(day)] ?? [],
              calendarStyle: const CalendarStyle(
                markerDecoration: BoxDecoration(
                  color: Colors.black87,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: selectedEvents.isEmpty
                  ? const Center(child: Text('No se registraron actividades este día.'))
                  : ListView.separated(
                      itemCount: selectedEvents.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final entry = selectedEvents[index];
                        final completed = entry['completed'] == true;
                        final docId = entry['docId'] as String?;
                        return Card(
                          child: ListTile(
                            title: Text(entry['title'] ?? 'Tema'),
                            subtitle: Text(
                              'Intensidad: ${entry['intensity']}'
                              '${completed ? ' · Completada' : ''}',
                            ),
                            trailing:
                                docId != null ? const Icon(Icons.chevron_right) : null,
                            onTap: docId == null
                                ? null
                                : () {
                                    final activities =
                                        (entry['activities'] as List<dynamic>? ?? [])
                                            .map((e) => (e as Map).cast<String, dynamic>())
                                            .toList();
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => ActividadesScreen(
                                          activities: activities,
                                          screenTitle:
                                              entry['title']?.toString() ?? 'Tema',
                                          activityDocId: docId,
                                          userId: _user?.uid,
                                        ),
                                      ),
                                    );
                                  },
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildNotificationsTab() {
    final stream = _userActivitiesStream();
    if (stream == null) {
      return const Center(child: Text('Inicia sesiÃ³n para ver tus notificaciones.'));
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Error al cargar las notificaciones.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final now = DateTime.now();
        final docs = snapshot.data!.docs;
        final pending = <QueryDocumentSnapshot<Map<String, dynamic>>>[];

        for (final doc in docs) {
          final data = doc.data();
          if (data['completedAt'] != null) {
            NotificationService.instance.cancelActivityReminder(doc.id);
            _scheduledReminderIds.remove(doc.id);
            continue;
          }
          final createdAt = _extractCreatedAt(data);
          if (createdAt == null) continue;
          if (now.difference(createdAt).inDays >= 1) {
            pending.add(doc);
            if (!_scheduledReminderIds.contains(doc.id)) {
              NotificationService.instance.scheduleDailyPendingActivityReminder(
                activityId: doc.id,
                title: (data['title'] ?? 'Actividad pendiente').toString(),
                startFrom: createdAt,
              );
              _scheduledReminderIds.add(doc.id);
            }
          }
        }

        if (pending.isEmpty) {
          return const Center(child: Text('No hay notificaciones pendientes.'));
        }

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: pending.length,
          itemBuilder: (context, index) {
            final doc = pending[index];
            final data = doc.data();
            final title = (data['title'] ?? 'Actividad pendiente').toString();
            final createdAt = _extractCreatedAt(data);
            final days = createdAt != null ? now.difference(createdAt).inDays : null;
            final subtitle = days != null && days > 0
                ? 'Hace $days dÃ­as que no revisas este tema.'
                : 'Recordatorio pendiente.';

            return Card(
              child: ListTile(
                leading: const Icon(Icons.notifications_active, color: Colors.orange),
                title: Text(title),
                subtitle: Text(subtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  final activities = (data['activities'] as List<dynamic>? ?? [])
                      .map((e) => (e as Map).cast<String, dynamic>())
                      .toList();
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ActividadesScreen(
                        activities: activities,
                        screenTitle: title,
                        activityDocId: doc.id,
                        userId: _user?.uid,
                      ),
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _authSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 0,
        title: _isSearching
            ? SizedBox(
                height: 40,
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: 'Buscar...',
                    contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    filled: true,
                    fillColor: Colors.grey.shade100,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              )
            : InkWell(
                onTap: () => _onNavTap(0),
                child: Image.asset(
                  'assets/images/estudia.png',
                  height: 240,
                  width: 240,
                ),
              ),
        actions: [
          IconButton(
            icon: Icon(_isSearching ? Icons.close : Icons.search, color: Colors.black),
            onPressed: _toggleSearch,
          ),
        ],
        iconTheme: const IconThemeData(color: Colors.black),
      ),
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          // Home tab: keep existing menu content
          Column(
            children: [
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24.0),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pushNamed(context, '/generar_actividad');
                    },
                    icon: const Icon(Icons.add, color: Colors.black),
                    label: const Text(
                      'Nuevo Tema',
                      style: TextStyle(color: Colors.black, fontSize: 16),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.black, width: 2),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      backgroundColor: Colors.white,
                      elevation: 0,
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                ),
              ),
              // El resto del contenido del menï¿½ puede ir aquï¿½
              Expanded(child: _buildActivitiesList()),
            ],
          ),
          // Calendar tab
          _buildCalendarTab(),
          // Notifications tab
          _buildNotificationsTab(),
          // Profile tab
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircleAvatar(radius: 36, child: Icon(Icons.person, size: 36)),
                const SizedBox(height: 12),
                Text(
                  _user?.email ?? 'Sin usuario',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  _user?.uid ?? 'ID no disponible',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: 180,
                  child: ElevatedButton.icon(
                    onPressed: _isSigningOut ? null : _signOut,
                    icon: _isSigningOut
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.logout),
                    label: Text(_isSigningOut ? 'Cerrando...' : 'Cerrar sesiï¿½n'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.black,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: _onNavTap,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: Colors.black,
        unselectedItemColor: Colors.black38,
        showSelectedLabels: false,
        showUnselectedLabels: false,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home),
            label: 'Inicio',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.calendar_today),
            label: 'Calendario',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.notifications_none),
            label: 'Notificaciones',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.person_outline),
            label: 'Perfil',
          ),
        ],
      ),
    );
  }
}




