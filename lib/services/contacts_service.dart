import 'package:flutter_contacts/flutter_contacts.dart';

class ContactsService {
  bool _permissionGranted = false;
  final Map<String, String> _nameToPhone = <String, String>{};

  Future<void> initialize() async {
    if (!_supportsContacts) return;
    _permissionGranted = await FlutterContacts.permissions.has(PermissionType.read);
    if (!_permissionGranted) {
      final status = await FlutterContacts.permissions.request(PermissionType.read);
      _permissionGranted = status == PermissionStatus.granted ||
          status == PermissionStatus.limited;
    }
    if (!_permissionGranted) return;
    await _loadContacts();
  }

  Future<bool> hasPermission() async {
    if (!_supportsContacts) return false;
    if (_permissionGranted) return true;
    final status = await FlutterContacts.permissions.request(PermissionType.read);
    _permissionGranted = status == PermissionStatus.granted ||
        status == PermissionStatus.limited;
    if (_permissionGranted && _nameToPhone.isEmpty) {
      await _loadContacts();
    }
    return _permissionGranted;
  }

  String? findPhoneBySpokenName(String spokenName) {
    final normalized = _normalize(spokenName);
    if (normalized.isEmpty) return null;

    // Exact normalized match.
    final direct = _nameToPhone[normalized];
    if (direct != null) return direct;

    // Partial match fallback.
    for (final entry in _nameToPhone.entries) {
      if (entry.key.contains(normalized) || normalized.contains(entry.key)) {
        return entry.value;
      }
    }
    return null;
  }

  Future<void> _loadContacts() async {
    if (!_supportsContacts) return;
    final contacts = await FlutterContacts.getAll(
      properties: <ContactProperty>{ContactProperty.name, ContactProperty.phone},
    );
    _nameToPhone.clear();

    for (final contact in contacts) {
      if (contact.phones.isEmpty) continue;
      final phone = contact.phones.first.number.trim();
      if (phone.isEmpty) continue;

      final displayName = _normalize(contact.displayName ?? '');
      if (displayName.isNotEmpty) {
        _nameToPhone[displayName] = phone;
      }

      final firstName = _normalize(contact.name?.first ?? '');
      if (firstName.isNotEmpty) {
        _nameToPhone[firstName] = phone;
      }
    }
  }

  String _normalize(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim();
  }

  bool get _supportsContacts => true;
}

