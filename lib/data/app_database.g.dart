// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $ContactsTable extends Contacts with TableInfo<$ContactsTable, Contact> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ContactsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _fingerprintMeta = const VerificationMeta(
    'fingerprint',
  );
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
    'fingerprint',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ed25519PubMeta = const VerificationMeta(
    'ed25519Pub',
  );
  @override
  late final GeneratedColumn<Uint8List> ed25519Pub = GeneratedColumn<Uint8List>(
    'ed25519_pub',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _x25519PubMeta = const VerificationMeta(
    'x25519Pub',
  );
  @override
  late final GeneratedColumn<Uint8List> x25519Pub = GeneratedColumn<Uint8List>(
    'x25519_pub',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _verifiedMeta = const VerificationMeta(
    'verified',
  );
  @override
  late final GeneratedColumn<bool> verified = GeneratedColumn<bool>(
    'verified',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("verified" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _lastSeenAtMeta = const VerificationMeta(
    'lastSeenAt',
  );
  @override
  late final GeneratedColumn<int> lastSeenAt = GeneratedColumn<int>(
    'last_seen_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyChangedAtMeta = const VerificationMeta(
    'keyChangedAt',
  );
  @override
  late final GeneratedColumn<int> keyChangedAt = GeneratedColumn<int>(
    'key_changed_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    fingerprint,
    ed25519Pub,
    x25519Pub,
    displayName,
    verified,
    lastSeenAt,
    keyChangedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'contacts';
  @override
  VerificationContext validateIntegrity(
    Insertable<Contact> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('fingerprint')) {
      context.handle(
        _fingerprintMeta,
        fingerprint.isAcceptableOrUnknown(
          data['fingerprint']!,
          _fingerprintMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('ed25519_pub')) {
      context.handle(
        _ed25519PubMeta,
        ed25519Pub.isAcceptableOrUnknown(data['ed25519_pub']!, _ed25519PubMeta),
      );
    } else if (isInserting) {
      context.missing(_ed25519PubMeta);
    }
    if (data.containsKey('x25519_pub')) {
      context.handle(
        _x25519PubMeta,
        x25519Pub.isAcceptableOrUnknown(data['x25519_pub']!, _x25519PubMeta),
      );
    } else if (isInserting) {
      context.missing(_x25519PubMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('verified')) {
      context.handle(
        _verifiedMeta,
        verified.isAcceptableOrUnknown(data['verified']!, _verifiedMeta),
      );
    }
    if (data.containsKey('last_seen_at')) {
      context.handle(
        _lastSeenAtMeta,
        lastSeenAt.isAcceptableOrUnknown(
          data['last_seen_at']!,
          _lastSeenAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastSeenAtMeta);
    }
    if (data.containsKey('key_changed_at')) {
      context.handle(
        _keyChangedAtMeta,
        keyChangedAt.isAcceptableOrUnknown(
          data['key_changed_at']!,
          _keyChangedAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {fingerprint};
  @override
  Contact map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Contact(
      fingerprint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}fingerprint'],
      )!,
      ed25519Pub: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}ed25519_pub'],
      )!,
      x25519Pub: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}x25519_pub'],
      )!,
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      )!,
      verified: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}verified'],
      )!,
      lastSeenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_seen_at'],
      )!,
      keyChangedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}key_changed_at'],
      ),
    );
  }

  @override
  $ContactsTable createAlias(String alias) {
    return $ContactsTable(attachedDatabase, alias);
  }
}

class Contact extends DataClass implements Insertable<Contact> {
  /// Hex-encoded fingerprint of the contact's identity key. Primary key.
  final String fingerprint;

  /// Raw Ed25519 public key bytes (signing key).
  final Uint8List ed25519Pub;

  /// Raw X25519 public key bytes (key agreement key).
  final Uint8List x25519Pub;
  final String displayName;

  /// Whether the user has manually verified this contact's fingerprint
  /// (e.g. via QR / out-of-band comparison).
  final bool verified;

  /// Unix-epoch millis of the last time this contact was seen/announced.
  final int lastSeenAt;

  /// Unix-epoch millis of the last time this contact's keys changed, if
  /// ever (key-rotation / re-pairing detection). Null if never changed.
  final int? keyChangedAt;
  const Contact({
    required this.fingerprint,
    required this.ed25519Pub,
    required this.x25519Pub,
    required this.displayName,
    required this.verified,
    required this.lastSeenAt,
    this.keyChangedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['fingerprint'] = Variable<String>(fingerprint);
    map['ed25519_pub'] = Variable<Uint8List>(ed25519Pub);
    map['x25519_pub'] = Variable<Uint8List>(x25519Pub);
    map['display_name'] = Variable<String>(displayName);
    map['verified'] = Variable<bool>(verified);
    map['last_seen_at'] = Variable<int>(lastSeenAt);
    if (!nullToAbsent || keyChangedAt != null) {
      map['key_changed_at'] = Variable<int>(keyChangedAt);
    }
    return map;
  }

  ContactsCompanion toCompanion(bool nullToAbsent) {
    return ContactsCompanion(
      fingerprint: Value(fingerprint),
      ed25519Pub: Value(ed25519Pub),
      x25519Pub: Value(x25519Pub),
      displayName: Value(displayName),
      verified: Value(verified),
      lastSeenAt: Value(lastSeenAt),
      keyChangedAt: keyChangedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(keyChangedAt),
    );
  }

  factory Contact.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Contact(
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      ed25519Pub: serializer.fromJson<Uint8List>(json['ed25519Pub']),
      x25519Pub: serializer.fromJson<Uint8List>(json['x25519Pub']),
      displayName: serializer.fromJson<String>(json['displayName']),
      verified: serializer.fromJson<bool>(json['verified']),
      lastSeenAt: serializer.fromJson<int>(json['lastSeenAt']),
      keyChangedAt: serializer.fromJson<int?>(json['keyChangedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'fingerprint': serializer.toJson<String>(fingerprint),
      'ed25519Pub': serializer.toJson<Uint8List>(ed25519Pub),
      'x25519Pub': serializer.toJson<Uint8List>(x25519Pub),
      'displayName': serializer.toJson<String>(displayName),
      'verified': serializer.toJson<bool>(verified),
      'lastSeenAt': serializer.toJson<int>(lastSeenAt),
      'keyChangedAt': serializer.toJson<int?>(keyChangedAt),
    };
  }

  Contact copyWith({
    String? fingerprint,
    Uint8List? ed25519Pub,
    Uint8List? x25519Pub,
    String? displayName,
    bool? verified,
    int? lastSeenAt,
    Value<int?> keyChangedAt = const Value.absent(),
  }) => Contact(
    fingerprint: fingerprint ?? this.fingerprint,
    ed25519Pub: ed25519Pub ?? this.ed25519Pub,
    x25519Pub: x25519Pub ?? this.x25519Pub,
    displayName: displayName ?? this.displayName,
    verified: verified ?? this.verified,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    keyChangedAt: keyChangedAt.present ? keyChangedAt.value : this.keyChangedAt,
  );
  Contact copyWithCompanion(ContactsCompanion data) {
    return Contact(
      fingerprint: data.fingerprint.present
          ? data.fingerprint.value
          : this.fingerprint,
      ed25519Pub: data.ed25519Pub.present
          ? data.ed25519Pub.value
          : this.ed25519Pub,
      x25519Pub: data.x25519Pub.present ? data.x25519Pub.value : this.x25519Pub,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      verified: data.verified.present ? data.verified.value : this.verified,
      lastSeenAt: data.lastSeenAt.present
          ? data.lastSeenAt.value
          : this.lastSeenAt,
      keyChangedAt: data.keyChangedAt.present
          ? data.keyChangedAt.value
          : this.keyChangedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Contact(')
          ..write('fingerprint: $fingerprint, ')
          ..write('ed25519Pub: $ed25519Pub, ')
          ..write('x25519Pub: $x25519Pub, ')
          ..write('displayName: $displayName, ')
          ..write('verified: $verified, ')
          ..write('lastSeenAt: $lastSeenAt, ')
          ..write('keyChangedAt: $keyChangedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    fingerprint,
    $driftBlobEquality.hash(ed25519Pub),
    $driftBlobEquality.hash(x25519Pub),
    displayName,
    verified,
    lastSeenAt,
    keyChangedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Contact &&
          other.fingerprint == this.fingerprint &&
          $driftBlobEquality.equals(other.ed25519Pub, this.ed25519Pub) &&
          $driftBlobEquality.equals(other.x25519Pub, this.x25519Pub) &&
          other.displayName == this.displayName &&
          other.verified == this.verified &&
          other.lastSeenAt == this.lastSeenAt &&
          other.keyChangedAt == this.keyChangedAt);
}

class ContactsCompanion extends UpdateCompanion<Contact> {
  final Value<String> fingerprint;
  final Value<Uint8List> ed25519Pub;
  final Value<Uint8List> x25519Pub;
  final Value<String> displayName;
  final Value<bool> verified;
  final Value<int> lastSeenAt;
  final Value<int?> keyChangedAt;
  final Value<int> rowid;
  const ContactsCompanion({
    this.fingerprint = const Value.absent(),
    this.ed25519Pub = const Value.absent(),
    this.x25519Pub = const Value.absent(),
    this.displayName = const Value.absent(),
    this.verified = const Value.absent(),
    this.lastSeenAt = const Value.absent(),
    this.keyChangedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ContactsCompanion.insert({
    required String fingerprint,
    required Uint8List ed25519Pub,
    required Uint8List x25519Pub,
    required String displayName,
    this.verified = const Value.absent(),
    required int lastSeenAt,
    this.keyChangedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : fingerprint = Value(fingerprint),
       ed25519Pub = Value(ed25519Pub),
       x25519Pub = Value(x25519Pub),
       displayName = Value(displayName),
       lastSeenAt = Value(lastSeenAt);
  static Insertable<Contact> custom({
    Expression<String>? fingerprint,
    Expression<Uint8List>? ed25519Pub,
    Expression<Uint8List>? x25519Pub,
    Expression<String>? displayName,
    Expression<bool>? verified,
    Expression<int>? lastSeenAt,
    Expression<int>? keyChangedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (ed25519Pub != null) 'ed25519_pub': ed25519Pub,
      if (x25519Pub != null) 'x25519_pub': x25519Pub,
      if (displayName != null) 'display_name': displayName,
      if (verified != null) 'verified': verified,
      if (lastSeenAt != null) 'last_seen_at': lastSeenAt,
      if (keyChangedAt != null) 'key_changed_at': keyChangedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ContactsCompanion copyWith({
    Value<String>? fingerprint,
    Value<Uint8List>? ed25519Pub,
    Value<Uint8List>? x25519Pub,
    Value<String>? displayName,
    Value<bool>? verified,
    Value<int>? lastSeenAt,
    Value<int?>? keyChangedAt,
    Value<int>? rowid,
  }) {
    return ContactsCompanion(
      fingerprint: fingerprint ?? this.fingerprint,
      ed25519Pub: ed25519Pub ?? this.ed25519Pub,
      x25519Pub: x25519Pub ?? this.x25519Pub,
      displayName: displayName ?? this.displayName,
      verified: verified ?? this.verified,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      keyChangedAt: keyChangedAt ?? this.keyChangedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (ed25519Pub.present) {
      map['ed25519_pub'] = Variable<Uint8List>(ed25519Pub.value);
    }
    if (x25519Pub.present) {
      map['x25519_pub'] = Variable<Uint8List>(x25519Pub.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (verified.present) {
      map['verified'] = Variable<bool>(verified.value);
    }
    if (lastSeenAt.present) {
      map['last_seen_at'] = Variable<int>(lastSeenAt.value);
    }
    if (keyChangedAt.present) {
      map['key_changed_at'] = Variable<int>(keyChangedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ContactsCompanion(')
          ..write('fingerprint: $fingerprint, ')
          ..write('ed25519Pub: $ed25519Pub, ')
          ..write('x25519Pub: $x25519Pub, ')
          ..write('displayName: $displayName, ')
          ..write('verified: $verified, ')
          ..write('lastSeenAt: $lastSeenAt, ')
          ..write('keyChangedAt: $keyChangedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ConversationsTable extends Conversations
    with TableInfo<$ConversationsTable, Conversation> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConversationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contactIdMeta = const VerificationMeta(
    'contactId',
  );
  @override
  late final GeneratedColumn<String> contactId = GeneratedColumn<String>(
    'contact_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, kind, contactId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'conversations';
  @override
  VerificationContext validateIntegrity(
    Insertable<Conversation> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('contact_id')) {
      context.handle(
        _contactIdMeta,
        contactId.isAcceptableOrUnknown(data['contact_id']!, _contactIdMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Conversation map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Conversation(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      contactId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}contact_id'],
      ),
    );
  }

  @override
  $ConversationsTable createAlias(String alias) {
    return $ConversationsTable(attachedDatabase, alias);
  }
}

class Conversation extends DataClass implements Insertable<Conversation> {
  final String id;

  /// 'dm' | 'nearby'
  final String kind;

  /// References [Contacts.fingerprint]; null for the 'nearby' conversation.
  final String? contactId;
  const Conversation({required this.id, required this.kind, this.contactId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    if (!nullToAbsent || contactId != null) {
      map['contact_id'] = Variable<String>(contactId);
    }
    return map;
  }

  ConversationsCompanion toCompanion(bool nullToAbsent) {
    return ConversationsCompanion(
      id: Value(id),
      kind: Value(kind),
      contactId: contactId == null && nullToAbsent
          ? const Value.absent()
          : Value(contactId),
    );
  }

  factory Conversation.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Conversation(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      contactId: serializer.fromJson<String?>(json['contactId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'contactId': serializer.toJson<String?>(contactId),
    };
  }

  Conversation copyWith({
    String? id,
    String? kind,
    Value<String?> contactId = const Value.absent(),
  }) => Conversation(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    contactId: contactId.present ? contactId.value : this.contactId,
  );
  Conversation copyWithCompanion(ConversationsCompanion data) {
    return Conversation(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      contactId: data.contactId.present ? data.contactId.value : this.contactId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Conversation(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('contactId: $contactId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, kind, contactId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Conversation &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.contactId == this.contactId);
}

class ConversationsCompanion extends UpdateCompanion<Conversation> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String?> contactId;
  final Value<int> rowid;
  const ConversationsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.contactId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ConversationsCompanion.insert({
    required String id,
    required String kind,
    this.contactId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind);
  static Insertable<Conversation> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? contactId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (contactId != null) 'contact_id': contactId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ConversationsCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String?>? contactId,
    Value<int>? rowid,
  }) {
    return ConversationsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      contactId: contactId ?? this.contactId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (contactId.present) {
      map['contact_id'] = Variable<String>(contactId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConversationsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('contactId: $contactId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessagesTable extends Messages with TableInfo<$MessagesTable, Message> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _senderIdMeta = const VerificationMeta(
    'senderId',
  );
  @override
  late final GeneratedColumn<String> senderId = GeneratedColumn<String>(
    'sender_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _fileIdMeta = const VerificationMeta('fileId');
  @override
  late final GeneratedColumn<String> fileId = GeneratedColumn<String>(
    'file_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deliveredAtMeta = const VerificationMeta(
    'deliveredAt',
  );
  @override
  late final GeneratedColumn<int> deliveredAt = GeneratedColumn<int>(
    'delivered_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _captionMeta = const VerificationMeta(
    'caption',
  );
  @override
  late final GeneratedColumn<String> caption = GeneratedColumn<String>(
    'caption',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    conversationId,
    senderId,
    kind,
    body,
    fileId,
    status,
    createdAt,
    deliveredAt,
    caption,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<Message> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('sender_id')) {
      context.handle(
        _senderIdMeta,
        senderId.isAcceptableOrUnknown(data['sender_id']!, _senderIdMeta),
      );
    } else if (isInserting) {
      context.missing(_senderIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    }
    if (data.containsKey('file_id')) {
      context.handle(
        _fileIdMeta,
        fileId.isAcceptableOrUnknown(data['file_id']!, _fileIdMeta),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('delivered_at')) {
      context.handle(
        _deliveredAtMeta,
        deliveredAt.isAcceptableOrUnknown(
          data['delivered_at']!,
          _deliveredAtMeta,
        ),
      );
    }
    if (data.containsKey('caption')) {
      context.handle(
        _captionMeta,
        caption.isAcceptableOrUnknown(data['caption']!, _captionMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Message map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Message(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      senderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sender_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      ),
      fileId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_id'],
      ),
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      deliveredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}delivered_at'],
      ),
      caption: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}caption'],
      ),
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class Message extends DataClass implements Insertable<Message> {
  final String id;

  /// References [Conversations.id].
  final String conversationId;

  /// References [Contacts.fingerprint] of the sender (or the local
  /// identity's fingerprint for outgoing messages).
  final String senderId;

  /// 'text' | 'file' | 'system'
  final String kind;

  /// Message text; null for pure file/system messages.
  final String? body;

  /// References [Files.id]; set when kind == 'file'.
  final String? fileId;

  /// 'sending' | 'sent' | 'delivered' | 'failed' | 'received'
  final String status;

  /// Unix-epoch millis when the message was created/sent.
  final int createdAt;

  /// Unix-epoch millis when a delivery receipt was received; null until
  /// then.
  final int? deliveredAt;

  /// Optional sender-authored caption for a `kind:'file'` message (F8). Kept
  /// separate from [body] (which holds the filename for file messages) so the
  /// filename and the caption never collide. Null = no caption.
  final String? caption;
  const Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.kind,
    this.body,
    this.fileId,
    required this.status,
    required this.createdAt,
    this.deliveredAt,
    this.caption,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['conversation_id'] = Variable<String>(conversationId);
    map['sender_id'] = Variable<String>(senderId);
    map['kind'] = Variable<String>(kind);
    if (!nullToAbsent || body != null) {
      map['body'] = Variable<String>(body);
    }
    if (!nullToAbsent || fileId != null) {
      map['file_id'] = Variable<String>(fileId);
    }
    map['status'] = Variable<String>(status);
    map['created_at'] = Variable<int>(createdAt);
    if (!nullToAbsent || deliveredAt != null) {
      map['delivered_at'] = Variable<int>(deliveredAt);
    }
    if (!nullToAbsent || caption != null) {
      map['caption'] = Variable<String>(caption);
    }
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      id: Value(id),
      conversationId: Value(conversationId),
      senderId: Value(senderId),
      kind: Value(kind),
      body: body == null && nullToAbsent ? const Value.absent() : Value(body),
      fileId: fileId == null && nullToAbsent
          ? const Value.absent()
          : Value(fileId),
      status: Value(status),
      createdAt: Value(createdAt),
      deliveredAt: deliveredAt == null && nullToAbsent
          ? const Value.absent()
          : Value(deliveredAt),
      caption: caption == null && nullToAbsent
          ? const Value.absent()
          : Value(caption),
    );
  }

  factory Message.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Message(
      id: serializer.fromJson<String>(json['id']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      senderId: serializer.fromJson<String>(json['senderId']),
      kind: serializer.fromJson<String>(json['kind']),
      body: serializer.fromJson<String?>(json['body']),
      fileId: serializer.fromJson<String?>(json['fileId']),
      status: serializer.fromJson<String>(json['status']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      deliveredAt: serializer.fromJson<int?>(json['deliveredAt']),
      caption: serializer.fromJson<String?>(json['caption']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'conversationId': serializer.toJson<String>(conversationId),
      'senderId': serializer.toJson<String>(senderId),
      'kind': serializer.toJson<String>(kind),
      'body': serializer.toJson<String?>(body),
      'fileId': serializer.toJson<String?>(fileId),
      'status': serializer.toJson<String>(status),
      'createdAt': serializer.toJson<int>(createdAt),
      'deliveredAt': serializer.toJson<int?>(deliveredAt),
      'caption': serializer.toJson<String?>(caption),
    };
  }

  Message copyWith({
    String? id,
    String? conversationId,
    String? senderId,
    String? kind,
    Value<String?> body = const Value.absent(),
    Value<String?> fileId = const Value.absent(),
    String? status,
    int? createdAt,
    Value<int?> deliveredAt = const Value.absent(),
    Value<String?> caption = const Value.absent(),
  }) => Message(
    id: id ?? this.id,
    conversationId: conversationId ?? this.conversationId,
    senderId: senderId ?? this.senderId,
    kind: kind ?? this.kind,
    body: body.present ? body.value : this.body,
    fileId: fileId.present ? fileId.value : this.fileId,
    status: status ?? this.status,
    createdAt: createdAt ?? this.createdAt,
    deliveredAt: deliveredAt.present ? deliveredAt.value : this.deliveredAt,
    caption: caption.present ? caption.value : this.caption,
  );
  Message copyWithCompanion(MessagesCompanion data) {
    return Message(
      id: data.id.present ? data.id.value : this.id,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      senderId: data.senderId.present ? data.senderId.value : this.senderId,
      kind: data.kind.present ? data.kind.value : this.kind,
      body: data.body.present ? data.body.value : this.body,
      fileId: data.fileId.present ? data.fileId.value : this.fileId,
      status: data.status.present ? data.status.value : this.status,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      deliveredAt: data.deliveredAt.present
          ? data.deliveredAt.value
          : this.deliveredAt,
      caption: data.caption.present ? data.caption.value : this.caption,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Message(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('senderId: $senderId, ')
          ..write('kind: $kind, ')
          ..write('body: $body, ')
          ..write('fileId: $fileId, ')
          ..write('status: $status, ')
          ..write('createdAt: $createdAt, ')
          ..write('deliveredAt: $deliveredAt, ')
          ..write('caption: $caption')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    conversationId,
    senderId,
    kind,
    body,
    fileId,
    status,
    createdAt,
    deliveredAt,
    caption,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Message &&
          other.id == this.id &&
          other.conversationId == this.conversationId &&
          other.senderId == this.senderId &&
          other.kind == this.kind &&
          other.body == this.body &&
          other.fileId == this.fileId &&
          other.status == this.status &&
          other.createdAt == this.createdAt &&
          other.deliveredAt == this.deliveredAt &&
          other.caption == this.caption);
}

class MessagesCompanion extends UpdateCompanion<Message> {
  final Value<String> id;
  final Value<String> conversationId;
  final Value<String> senderId;
  final Value<String> kind;
  final Value<String?> body;
  final Value<String?> fileId;
  final Value<String> status;
  final Value<int> createdAt;
  final Value<int?> deliveredAt;
  final Value<String?> caption;
  final Value<int> rowid;
  const MessagesCompanion({
    this.id = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.senderId = const Value.absent(),
    this.kind = const Value.absent(),
    this.body = const Value.absent(),
    this.fileId = const Value.absent(),
    this.status = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.deliveredAt = const Value.absent(),
    this.caption = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MessagesCompanion.insert({
    required String id,
    required String conversationId,
    required String senderId,
    required String kind,
    this.body = const Value.absent(),
    this.fileId = const Value.absent(),
    required String status,
    required int createdAt,
    this.deliveredAt = const Value.absent(),
    this.caption = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       conversationId = Value(conversationId),
       senderId = Value(senderId),
       kind = Value(kind),
       status = Value(status),
       createdAt = Value(createdAt);
  static Insertable<Message> custom({
    Expression<String>? id,
    Expression<String>? conversationId,
    Expression<String>? senderId,
    Expression<String>? kind,
    Expression<String>? body,
    Expression<String>? fileId,
    Expression<String>? status,
    Expression<int>? createdAt,
    Expression<int>? deliveredAt,
    Expression<String>? caption,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (conversationId != null) 'conversation_id': conversationId,
      if (senderId != null) 'sender_id': senderId,
      if (kind != null) 'kind': kind,
      if (body != null) 'body': body,
      if (fileId != null) 'file_id': fileId,
      if (status != null) 'status': status,
      if (createdAt != null) 'created_at': createdAt,
      if (deliveredAt != null) 'delivered_at': deliveredAt,
      if (caption != null) 'caption': caption,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MessagesCompanion copyWith({
    Value<String>? id,
    Value<String>? conversationId,
    Value<String>? senderId,
    Value<String>? kind,
    Value<String?>? body,
    Value<String?>? fileId,
    Value<String>? status,
    Value<int>? createdAt,
    Value<int?>? deliveredAt,
    Value<String?>? caption,
    Value<int>? rowid,
  }) {
    return MessagesCompanion(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      senderId: senderId ?? this.senderId,
      kind: kind ?? this.kind,
      body: body ?? this.body,
      fileId: fileId ?? this.fileId,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      deliveredAt: deliveredAt ?? this.deliveredAt,
      caption: caption ?? this.caption,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (senderId.present) {
      map['sender_id'] = Variable<String>(senderId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (fileId.present) {
      map['file_id'] = Variable<String>(fileId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (deliveredAt.present) {
      map['delivered_at'] = Variable<int>(deliveredAt.value);
    }
    if (caption.present) {
      map['caption'] = Variable<String>(caption.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('senderId: $senderId, ')
          ..write('kind: $kind, ')
          ..write('body: $body, ')
          ..write('fileId: $fileId, ')
          ..write('status: $status, ')
          ..write('createdAt: $createdAt, ')
          ..write('deliveredAt: $deliveredAt, ')
          ..write('caption: $caption, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FilesTable extends Files with TableInfo<$FilesTable, FileRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mimeMeta = const VerificationMeta('mime');
  @override
  late final GeneratedColumn<String> mime = GeneratedColumn<String>(
    'mime',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sizeMeta = const VerificationMeta('size');
  @override
  late final GeneratedColumn<int> size = GeneratedColumn<int>(
    'size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<String> sha256 = GeneratedColumn<String>(
    'sha256',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _localPathMeta = const VerificationMeta(
    'localPath',
  );
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
    'local_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _directionMeta = const VerificationMeta(
    'direction',
  );
  @override
  late final GeneratedColumn<String> direction = GeneratedColumn<String>(
    'direction',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bytesTransferredMeta = const VerificationMeta(
    'bytesTransferred',
  );
  @override
  late final GeneratedColumn<int> bytesTransferred = GeneratedColumn<int>(
    'bytes_transferred',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _viewOnceMeta = const VerificationMeta(
    'viewOnce',
  );
  @override
  late final GeneratedColumn<bool> viewOnce = GeneratedColumn<bool>(
    'view_once',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("view_once" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _viewedAtMeta = const VerificationMeta(
    'viewedAt',
  );
  @override
  late final GeneratedColumn<int> viewedAt = GeneratedColumn<int>(
    'viewed_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    mime,
    size,
    sha256,
    localPath,
    direction,
    state,
    bytesTransferred,
    durationMs,
    viewOnce,
    viewedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'files';
  @override
  VerificationContext validateIntegrity(
    Insertable<FileRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('mime')) {
      context.handle(
        _mimeMeta,
        mime.isAcceptableOrUnknown(data['mime']!, _mimeMeta),
      );
    } else if (isInserting) {
      context.missing(_mimeMeta);
    }
    if (data.containsKey('size')) {
      context.handle(
        _sizeMeta,
        size.isAcceptableOrUnknown(data['size']!, _sizeMeta),
      );
    } else if (isInserting) {
      context.missing(_sizeMeta);
    }
    if (data.containsKey('sha256')) {
      context.handle(
        _sha256Meta,
        sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta),
      );
    } else if (isInserting) {
      context.missing(_sha256Meta);
    }
    if (data.containsKey('local_path')) {
      context.handle(
        _localPathMeta,
        localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta),
      );
    }
    if (data.containsKey('direction')) {
      context.handle(
        _directionMeta,
        direction.isAcceptableOrUnknown(data['direction']!, _directionMeta),
      );
    } else if (isInserting) {
      context.missing(_directionMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('bytes_transferred')) {
      context.handle(
        _bytesTransferredMeta,
        bytesTransferred.isAcceptableOrUnknown(
          data['bytes_transferred']!,
          _bytesTransferredMeta,
        ),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('view_once')) {
      context.handle(
        _viewOnceMeta,
        viewOnce.isAcceptableOrUnknown(data['view_once']!, _viewOnceMeta),
      );
    }
    if (data.containsKey('viewed_at')) {
      context.handle(
        _viewedAtMeta,
        viewedAt.isAcceptableOrUnknown(data['viewed_at']!, _viewedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  FileRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FileRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      mime: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mime'],
      )!,
      size: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size'],
      )!,
      sha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sha256'],
      )!,
      localPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_path'],
      ),
      direction: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}direction'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      bytesTransferred: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bytes_transferred'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      ),
      viewOnce: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}view_once'],
      )!,
      viewedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}viewed_at'],
      ),
    );
  }

  @override
  $FilesTable createAlias(String alias) {
    return $FilesTable(attachedDatabase, alias);
  }
}

class FileRow extends DataClass implements Insertable<FileRow> {
  final String id;
  final String name;
  final String mime;
  final int size;

  /// Hex-encoded SHA-256 digest of the file contents, used for integrity
  /// verification per spec §13.
  final String sha256;

  /// Path in app documents storage once the file is fully received/
  /// available locally; null until then.
  final String? localPath;

  /// 'incoming' | 'outgoing'
  final String direction;

  /// Free-form transfer state (e.g. 'pending', 'transferring', 'complete',
  /// 'failed').
  final String state;
  final int bytesTransferred;

  /// Duration of an audio file in milliseconds, if known. Set at send time
  /// for outgoing voice notes (from the recording timer) and back-filled on
  /// first playback-surface build for incoming ones (probed from the saved
  /// file). Null for non-audio files and for audio rows not yet probed.
  final int? durationMs;

  /// True when this file was sent/received as view-once media (F5): the
  /// receiver may open it exactly once, after which its bytes are deleted.
  final bool viewOnce;

  /// Unix-epoch millis when a view-once file was opened (burned); null
  /// until viewed. Deliberately NOT carried forward by FileRepository.upsert
  /// — see that class's doc.
  final int? viewedAt;
  const FileRow({
    required this.id,
    required this.name,
    required this.mime,
    required this.size,
    required this.sha256,
    this.localPath,
    required this.direction,
    required this.state,
    required this.bytesTransferred,
    this.durationMs,
    required this.viewOnce,
    this.viewedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['mime'] = Variable<String>(mime);
    map['size'] = Variable<int>(size);
    map['sha256'] = Variable<String>(sha256);
    if (!nullToAbsent || localPath != null) {
      map['local_path'] = Variable<String>(localPath);
    }
    map['direction'] = Variable<String>(direction);
    map['state'] = Variable<String>(state);
    map['bytes_transferred'] = Variable<int>(bytesTransferred);
    if (!nullToAbsent || durationMs != null) {
      map['duration_ms'] = Variable<int>(durationMs);
    }
    map['view_once'] = Variable<bool>(viewOnce);
    if (!nullToAbsent || viewedAt != null) {
      map['viewed_at'] = Variable<int>(viewedAt);
    }
    return map;
  }

  FilesCompanion toCompanion(bool nullToAbsent) {
    return FilesCompanion(
      id: Value(id),
      name: Value(name),
      mime: Value(mime),
      size: Value(size),
      sha256: Value(sha256),
      localPath: localPath == null && nullToAbsent
          ? const Value.absent()
          : Value(localPath),
      direction: Value(direction),
      state: Value(state),
      bytesTransferred: Value(bytesTransferred),
      durationMs: durationMs == null && nullToAbsent
          ? const Value.absent()
          : Value(durationMs),
      viewOnce: Value(viewOnce),
      viewedAt: viewedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(viewedAt),
    );
  }

  factory FileRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FileRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      mime: serializer.fromJson<String>(json['mime']),
      size: serializer.fromJson<int>(json['size']),
      sha256: serializer.fromJson<String>(json['sha256']),
      localPath: serializer.fromJson<String?>(json['localPath']),
      direction: serializer.fromJson<String>(json['direction']),
      state: serializer.fromJson<String>(json['state']),
      bytesTransferred: serializer.fromJson<int>(json['bytesTransferred']),
      durationMs: serializer.fromJson<int?>(json['durationMs']),
      viewOnce: serializer.fromJson<bool>(json['viewOnce']),
      viewedAt: serializer.fromJson<int?>(json['viewedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'mime': serializer.toJson<String>(mime),
      'size': serializer.toJson<int>(size),
      'sha256': serializer.toJson<String>(sha256),
      'localPath': serializer.toJson<String?>(localPath),
      'direction': serializer.toJson<String>(direction),
      'state': serializer.toJson<String>(state),
      'bytesTransferred': serializer.toJson<int>(bytesTransferred),
      'durationMs': serializer.toJson<int?>(durationMs),
      'viewOnce': serializer.toJson<bool>(viewOnce),
      'viewedAt': serializer.toJson<int?>(viewedAt),
    };
  }

  FileRow copyWith({
    String? id,
    String? name,
    String? mime,
    int? size,
    String? sha256,
    Value<String?> localPath = const Value.absent(),
    String? direction,
    String? state,
    int? bytesTransferred,
    Value<int?> durationMs = const Value.absent(),
    bool? viewOnce,
    Value<int?> viewedAt = const Value.absent(),
  }) => FileRow(
    id: id ?? this.id,
    name: name ?? this.name,
    mime: mime ?? this.mime,
    size: size ?? this.size,
    sha256: sha256 ?? this.sha256,
    localPath: localPath.present ? localPath.value : this.localPath,
    direction: direction ?? this.direction,
    state: state ?? this.state,
    bytesTransferred: bytesTransferred ?? this.bytesTransferred,
    durationMs: durationMs.present ? durationMs.value : this.durationMs,
    viewOnce: viewOnce ?? this.viewOnce,
    viewedAt: viewedAt.present ? viewedAt.value : this.viewedAt,
  );
  FileRow copyWithCompanion(FilesCompanion data) {
    return FileRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      mime: data.mime.present ? data.mime.value : this.mime,
      size: data.size.present ? data.size.value : this.size,
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      direction: data.direction.present ? data.direction.value : this.direction,
      state: data.state.present ? data.state.value : this.state,
      bytesTransferred: data.bytesTransferred.present
          ? data.bytesTransferred.value
          : this.bytesTransferred,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      viewOnce: data.viewOnce.present ? data.viewOnce.value : this.viewOnce,
      viewedAt: data.viewedAt.present ? data.viewedAt.value : this.viewedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FileRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('mime: $mime, ')
          ..write('size: $size, ')
          ..write('sha256: $sha256, ')
          ..write('localPath: $localPath, ')
          ..write('direction: $direction, ')
          ..write('state: $state, ')
          ..write('bytesTransferred: $bytesTransferred, ')
          ..write('durationMs: $durationMs, ')
          ..write('viewOnce: $viewOnce, ')
          ..write('viewedAt: $viewedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    mime,
    size,
    sha256,
    localPath,
    direction,
    state,
    bytesTransferred,
    durationMs,
    viewOnce,
    viewedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FileRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.mime == this.mime &&
          other.size == this.size &&
          other.sha256 == this.sha256 &&
          other.localPath == this.localPath &&
          other.direction == this.direction &&
          other.state == this.state &&
          other.bytesTransferred == this.bytesTransferred &&
          other.durationMs == this.durationMs &&
          other.viewOnce == this.viewOnce &&
          other.viewedAt == this.viewedAt);
}

class FilesCompanion extends UpdateCompanion<FileRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> mime;
  final Value<int> size;
  final Value<String> sha256;
  final Value<String?> localPath;
  final Value<String> direction;
  final Value<String> state;
  final Value<int> bytesTransferred;
  final Value<int?> durationMs;
  final Value<bool> viewOnce;
  final Value<int?> viewedAt;
  final Value<int> rowid;
  const FilesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.mime = const Value.absent(),
    this.size = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.localPath = const Value.absent(),
    this.direction = const Value.absent(),
    this.state = const Value.absent(),
    this.bytesTransferred = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.viewOnce = const Value.absent(),
    this.viewedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FilesCompanion.insert({
    required String id,
    required String name,
    required String mime,
    required int size,
    required String sha256,
    this.localPath = const Value.absent(),
    required String direction,
    required String state,
    this.bytesTransferred = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.viewOnce = const Value.absent(),
    this.viewedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       mime = Value(mime),
       size = Value(size),
       sha256 = Value(sha256),
       direction = Value(direction),
       state = Value(state);
  static Insertable<FileRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? mime,
    Expression<int>? size,
    Expression<String>? sha256,
    Expression<String>? localPath,
    Expression<String>? direction,
    Expression<String>? state,
    Expression<int>? bytesTransferred,
    Expression<int>? durationMs,
    Expression<bool>? viewOnce,
    Expression<int>? viewedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (mime != null) 'mime': mime,
      if (size != null) 'size': size,
      if (sha256 != null) 'sha256': sha256,
      if (localPath != null) 'local_path': localPath,
      if (direction != null) 'direction': direction,
      if (state != null) 'state': state,
      if (bytesTransferred != null) 'bytes_transferred': bytesTransferred,
      if (durationMs != null) 'duration_ms': durationMs,
      if (viewOnce != null) 'view_once': viewOnce,
      if (viewedAt != null) 'viewed_at': viewedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FilesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? mime,
    Value<int>? size,
    Value<String>? sha256,
    Value<String?>? localPath,
    Value<String>? direction,
    Value<String>? state,
    Value<int>? bytesTransferred,
    Value<int?>? durationMs,
    Value<bool>? viewOnce,
    Value<int?>? viewedAt,
    Value<int>? rowid,
  }) {
    return FilesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      mime: mime ?? this.mime,
      size: size ?? this.size,
      sha256: sha256 ?? this.sha256,
      localPath: localPath ?? this.localPath,
      direction: direction ?? this.direction,
      state: state ?? this.state,
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      durationMs: durationMs ?? this.durationMs,
      viewOnce: viewOnce ?? this.viewOnce,
      viewedAt: viewedAt ?? this.viewedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (mime.present) {
      map['mime'] = Variable<String>(mime.value);
    }
    if (size.present) {
      map['size'] = Variable<int>(size.value);
    }
    if (sha256.present) {
      map['sha256'] = Variable<String>(sha256.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (direction.present) {
      map['direction'] = Variable<String>(direction.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (bytesTransferred.present) {
      map['bytes_transferred'] = Variable<int>(bytesTransferred.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (viewOnce.present) {
      map['view_once'] = Variable<bool>(viewOnce.value);
    }
    if (viewedAt.present) {
      map['viewed_at'] = Variable<int>(viewedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FilesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('mime: $mime, ')
          ..write('size: $size, ')
          ..write('sha256: $sha256, ')
          ..write('localPath: $localPath, ')
          ..write('direction: $direction, ')
          ..write('state: $state, ')
          ..write('bytesTransferred: $bytesTransferred, ')
          ..write('durationMs: $durationMs, ')
          ..write('viewOnce: $viewOnce, ')
          ..write('viewedAt: $viewedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ForwardQueueRowsTable extends ForwardQueueRows
    with TableInfo<$ForwardQueueRowsTable, ForwardQueueRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ForwardQueueRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _packetIdMeta = const VerificationMeta(
    'packetId',
  );
  @override
  late final GeneratedColumn<String> packetId = GeneratedColumn<String>(
    'packet_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recipientIdMeta = const VerificationMeta(
    'recipientId',
  );
  @override
  late final GeneratedColumn<String> recipientId = GeneratedColumn<String>(
    'recipient_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _packetBytesMeta = const VerificationMeta(
    'packetBytes',
  );
  @override
  late final GeneratedColumn<Uint8List> packetBytes =
      GeneratedColumn<Uint8List>(
        'packet_bytes',
        aliasedName,
        false,
        type: DriftSqlType.blob,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _queuedAtMeta = const VerificationMeta(
    'queuedAt',
  );
  @override
  late final GeneratedColumn<int> queuedAt = GeneratedColumn<int>(
    'queued_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _expiresAtMeta = const VerificationMeta(
    'expiresAt',
  );
  @override
  late final GeneratedColumn<int> expiresAt = GeneratedColumn<int>(
    'expires_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    packetId,
    recipientId,
    packetBytes,
    queuedAt,
    expiresAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'forward_queue_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<ForwardQueueRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('packet_id')) {
      context.handle(
        _packetIdMeta,
        packetId.isAcceptableOrUnknown(data['packet_id']!, _packetIdMeta),
      );
    } else if (isInserting) {
      context.missing(_packetIdMeta);
    }
    if (data.containsKey('recipient_id')) {
      context.handle(
        _recipientIdMeta,
        recipientId.isAcceptableOrUnknown(
          data['recipient_id']!,
          _recipientIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_recipientIdMeta);
    }
    if (data.containsKey('packet_bytes')) {
      context.handle(
        _packetBytesMeta,
        packetBytes.isAcceptableOrUnknown(
          data['packet_bytes']!,
          _packetBytesMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_packetBytesMeta);
    }
    if (data.containsKey('queued_at')) {
      context.handle(
        _queuedAtMeta,
        queuedAt.isAcceptableOrUnknown(data['queued_at']!, _queuedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_queuedAtMeta);
    }
    if (data.containsKey('expires_at')) {
      context.handle(
        _expiresAtMeta,
        expiresAt.isAcceptableOrUnknown(data['expires_at']!, _expiresAtMeta),
      );
    } else if (isInserting) {
      context.missing(_expiresAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {packetId};
  @override
  ForwardQueueRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ForwardQueueRow(
      packetId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}packet_id'],
      )!,
      recipientId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recipient_id'],
      )!,
      packetBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}packet_bytes'],
      )!,
      queuedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}queued_at'],
      )!,
      expiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}expires_at'],
      )!,
    );
  }

  @override
  $ForwardQueueRowsTable createAlias(String alias) {
    return $ForwardQueueRowsTable(attachedDatabase, alias);
  }
}

class ForwardQueueRow extends DataClass implements Insertable<ForwardQueueRow> {
  /// Hex-encoded packet id. Primary key.
  final String packetId;

  /// Fingerprint of the intended final recipient.
  final String recipientId;

  /// Raw serialized wire packet bytes.
  final Uint8List packetBytes;

  /// Unix-epoch millis when this packet was enqueued.
  final int queuedAt;

  /// Unix-epoch millis after which this packet should be dropped.
  final int expiresAt;
  const ForwardQueueRow({
    required this.packetId,
    required this.recipientId,
    required this.packetBytes,
    required this.queuedAt,
    required this.expiresAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['packet_id'] = Variable<String>(packetId);
    map['recipient_id'] = Variable<String>(recipientId);
    map['packet_bytes'] = Variable<Uint8List>(packetBytes);
    map['queued_at'] = Variable<int>(queuedAt);
    map['expires_at'] = Variable<int>(expiresAt);
    return map;
  }

  ForwardQueueRowsCompanion toCompanion(bool nullToAbsent) {
    return ForwardQueueRowsCompanion(
      packetId: Value(packetId),
      recipientId: Value(recipientId),
      packetBytes: Value(packetBytes),
      queuedAt: Value(queuedAt),
      expiresAt: Value(expiresAt),
    );
  }

  factory ForwardQueueRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ForwardQueueRow(
      packetId: serializer.fromJson<String>(json['packetId']),
      recipientId: serializer.fromJson<String>(json['recipientId']),
      packetBytes: serializer.fromJson<Uint8List>(json['packetBytes']),
      queuedAt: serializer.fromJson<int>(json['queuedAt']),
      expiresAt: serializer.fromJson<int>(json['expiresAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'packetId': serializer.toJson<String>(packetId),
      'recipientId': serializer.toJson<String>(recipientId),
      'packetBytes': serializer.toJson<Uint8List>(packetBytes),
      'queuedAt': serializer.toJson<int>(queuedAt),
      'expiresAt': serializer.toJson<int>(expiresAt),
    };
  }

  ForwardQueueRow copyWith({
    String? packetId,
    String? recipientId,
    Uint8List? packetBytes,
    int? queuedAt,
    int? expiresAt,
  }) => ForwardQueueRow(
    packetId: packetId ?? this.packetId,
    recipientId: recipientId ?? this.recipientId,
    packetBytes: packetBytes ?? this.packetBytes,
    queuedAt: queuedAt ?? this.queuedAt,
    expiresAt: expiresAt ?? this.expiresAt,
  );
  ForwardQueueRow copyWithCompanion(ForwardQueueRowsCompanion data) {
    return ForwardQueueRow(
      packetId: data.packetId.present ? data.packetId.value : this.packetId,
      recipientId: data.recipientId.present
          ? data.recipientId.value
          : this.recipientId,
      packetBytes: data.packetBytes.present
          ? data.packetBytes.value
          : this.packetBytes,
      queuedAt: data.queuedAt.present ? data.queuedAt.value : this.queuedAt,
      expiresAt: data.expiresAt.present ? data.expiresAt.value : this.expiresAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ForwardQueueRow(')
          ..write('packetId: $packetId, ')
          ..write('recipientId: $recipientId, ')
          ..write('packetBytes: $packetBytes, ')
          ..write('queuedAt: $queuedAt, ')
          ..write('expiresAt: $expiresAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    packetId,
    recipientId,
    $driftBlobEquality.hash(packetBytes),
    queuedAt,
    expiresAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ForwardQueueRow &&
          other.packetId == this.packetId &&
          other.recipientId == this.recipientId &&
          $driftBlobEquality.equals(other.packetBytes, this.packetBytes) &&
          other.queuedAt == this.queuedAt &&
          other.expiresAt == this.expiresAt);
}

class ForwardQueueRowsCompanion extends UpdateCompanion<ForwardQueueRow> {
  final Value<String> packetId;
  final Value<String> recipientId;
  final Value<Uint8List> packetBytes;
  final Value<int> queuedAt;
  final Value<int> expiresAt;
  final Value<int> rowid;
  const ForwardQueueRowsCompanion({
    this.packetId = const Value.absent(),
    this.recipientId = const Value.absent(),
    this.packetBytes = const Value.absent(),
    this.queuedAt = const Value.absent(),
    this.expiresAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ForwardQueueRowsCompanion.insert({
    required String packetId,
    required String recipientId,
    required Uint8List packetBytes,
    required int queuedAt,
    required int expiresAt,
    this.rowid = const Value.absent(),
  }) : packetId = Value(packetId),
       recipientId = Value(recipientId),
       packetBytes = Value(packetBytes),
       queuedAt = Value(queuedAt),
       expiresAt = Value(expiresAt);
  static Insertable<ForwardQueueRow> custom({
    Expression<String>? packetId,
    Expression<String>? recipientId,
    Expression<Uint8List>? packetBytes,
    Expression<int>? queuedAt,
    Expression<int>? expiresAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (packetId != null) 'packet_id': packetId,
      if (recipientId != null) 'recipient_id': recipientId,
      if (packetBytes != null) 'packet_bytes': packetBytes,
      if (queuedAt != null) 'queued_at': queuedAt,
      if (expiresAt != null) 'expires_at': expiresAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ForwardQueueRowsCompanion copyWith({
    Value<String>? packetId,
    Value<String>? recipientId,
    Value<Uint8List>? packetBytes,
    Value<int>? queuedAt,
    Value<int>? expiresAt,
    Value<int>? rowid,
  }) {
    return ForwardQueueRowsCompanion(
      packetId: packetId ?? this.packetId,
      recipientId: recipientId ?? this.recipientId,
      packetBytes: packetBytes ?? this.packetBytes,
      queuedAt: queuedAt ?? this.queuedAt,
      expiresAt: expiresAt ?? this.expiresAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (packetId.present) {
      map['packet_id'] = Variable<String>(packetId.value);
    }
    if (recipientId.present) {
      map['recipient_id'] = Variable<String>(recipientId.value);
    }
    if (packetBytes.present) {
      map['packet_bytes'] = Variable<Uint8List>(packetBytes.value);
    }
    if (queuedAt.present) {
      map['queued_at'] = Variable<int>(queuedAt.value);
    }
    if (expiresAt.present) {
      map['expires_at'] = Variable<int>(expiresAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ForwardQueueRowsCompanion(')
          ..write('packetId: $packetId, ')
          ..write('recipientId: $recipientId, ')
          ..write('packetBytes: $packetBytes, ')
          ..write('queuedAt: $queuedAt, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SeenPacketsTable extends SeenPackets
    with TableInfo<$SeenPacketsTable, SeenPacket> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SeenPacketsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _messageIdMeta = const VerificationMeta(
    'messageId',
  );
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
    'message_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _seenAtMeta = const VerificationMeta('seenAt');
  @override
  late final GeneratedColumn<int> seenAt = GeneratedColumn<int>(
    'seen_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [messageId, seenAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'seen_packets';
  @override
  VerificationContext validateIntegrity(
    Insertable<SeenPacket> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('message_id')) {
      context.handle(
        _messageIdMeta,
        messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_messageIdMeta);
    }
    if (data.containsKey('seen_at')) {
      context.handle(
        _seenAtMeta,
        seenAt.isAcceptableOrUnknown(data['seen_at']!, _seenAtMeta),
      );
    } else if (isInserting) {
      context.missing(_seenAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {messageId};
  @override
  SeenPacket map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SeenPacket(
      messageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}message_id'],
      )!,
      seenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seen_at'],
      )!,
    );
  }

  @override
  $SeenPacketsTable createAlias(String alias) {
    return $SeenPacketsTable(attachedDatabase, alias);
  }
}

class SeenPacket extends DataClass implements Insertable<SeenPacket> {
  final String messageId;

  /// Unix-epoch millis when this message id was first seen.
  final int seenAt;
  const SeenPacket({required this.messageId, required this.seenAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['message_id'] = Variable<String>(messageId);
    map['seen_at'] = Variable<int>(seenAt);
    return map;
  }

  SeenPacketsCompanion toCompanion(bool nullToAbsent) {
    return SeenPacketsCompanion(
      messageId: Value(messageId),
      seenAt: Value(seenAt),
    );
  }

  factory SeenPacket.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SeenPacket(
      messageId: serializer.fromJson<String>(json['messageId']),
      seenAt: serializer.fromJson<int>(json['seenAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'messageId': serializer.toJson<String>(messageId),
      'seenAt': serializer.toJson<int>(seenAt),
    };
  }

  SeenPacket copyWith({String? messageId, int? seenAt}) => SeenPacket(
    messageId: messageId ?? this.messageId,
    seenAt: seenAt ?? this.seenAt,
  );
  SeenPacket copyWithCompanion(SeenPacketsCompanion data) {
    return SeenPacket(
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      seenAt: data.seenAt.present ? data.seenAt.value : this.seenAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SeenPacket(')
          ..write('messageId: $messageId, ')
          ..write('seenAt: $seenAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(messageId, seenAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeenPacket &&
          other.messageId == this.messageId &&
          other.seenAt == this.seenAt);
}

class SeenPacketsCompanion extends UpdateCompanion<SeenPacket> {
  final Value<String> messageId;
  final Value<int> seenAt;
  final Value<int> rowid;
  const SeenPacketsCompanion({
    this.messageId = const Value.absent(),
    this.seenAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SeenPacketsCompanion.insert({
    required String messageId,
    required int seenAt,
    this.rowid = const Value.absent(),
  }) : messageId = Value(messageId),
       seenAt = Value(seenAt);
  static Insertable<SeenPacket> custom({
    Expression<String>? messageId,
    Expression<int>? seenAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (messageId != null) 'message_id': messageId,
      if (seenAt != null) 'seen_at': seenAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SeenPacketsCompanion copyWith({
    Value<String>? messageId,
    Value<int>? seenAt,
    Value<int>? rowid,
  }) {
    return SeenPacketsCompanion(
      messageId: messageId ?? this.messageId,
      seenAt: seenAt ?? this.seenAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (seenAt.present) {
      map['seen_at'] = Variable<int>(seenAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SeenPacketsCompanion(')
          ..write('messageId: $messageId, ')
          ..write('seenAt: $seenAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $ContactsTable contacts = $ContactsTable(this);
  late final $ConversationsTable conversations = $ConversationsTable(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $FilesTable files = $FilesTable(this);
  late final $ForwardQueueRowsTable forwardQueueRows = $ForwardQueueRowsTable(
    this,
  );
  late final $SeenPacketsTable seenPackets = $SeenPacketsTable(this);
  late final Index idxMessagesConversationId = Index(
    'idx_messages_conversation_id',
    'CREATE INDEX idx_messages_conversation_id ON messages (conversation_id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    contacts,
    conversations,
    messages,
    files,
    forwardQueueRows,
    seenPackets,
    idxMessagesConversationId,
  ];
}

typedef $$ContactsTableCreateCompanionBuilder =
    ContactsCompanion Function({
      required String fingerprint,
      required Uint8List ed25519Pub,
      required Uint8List x25519Pub,
      required String displayName,
      Value<bool> verified,
      required int lastSeenAt,
      Value<int?> keyChangedAt,
      Value<int> rowid,
    });
typedef $$ContactsTableUpdateCompanionBuilder =
    ContactsCompanion Function({
      Value<String> fingerprint,
      Value<Uint8List> ed25519Pub,
      Value<Uint8List> x25519Pub,
      Value<String> displayName,
      Value<bool> verified,
      Value<int> lastSeenAt,
      Value<int?> keyChangedAt,
      Value<int> rowid,
    });

class $$ContactsTableFilterComposer
    extends Composer<_$AppDatabase, $ContactsTable> {
  $$ContactsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get ed25519Pub => $composableBuilder(
    column: $table.ed25519Pub,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get x25519Pub => $composableBuilder(
    column: $table.x25519Pub,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get verified => $composableBuilder(
    column: $table.verified,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastSeenAt => $composableBuilder(
    column: $table.lastSeenAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get keyChangedAt => $composableBuilder(
    column: $table.keyChangedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ContactsTableOrderingComposer
    extends Composer<_$AppDatabase, $ContactsTable> {
  $$ContactsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get ed25519Pub => $composableBuilder(
    column: $table.ed25519Pub,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get x25519Pub => $composableBuilder(
    column: $table.x25519Pub,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get verified => $composableBuilder(
    column: $table.verified,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastSeenAt => $composableBuilder(
    column: $table.lastSeenAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get keyChangedAt => $composableBuilder(
    column: $table.keyChangedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ContactsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ContactsTable> {
  $$ContactsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get ed25519Pub => $composableBuilder(
    column: $table.ed25519Pub,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get x25519Pub =>
      $composableBuilder(column: $table.x25519Pub, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get verified =>
      $composableBuilder(column: $table.verified, builder: (column) => column);

  GeneratedColumn<int> get lastSeenAt => $composableBuilder(
    column: $table.lastSeenAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get keyChangedAt => $composableBuilder(
    column: $table.keyChangedAt,
    builder: (column) => column,
  );
}

class $$ContactsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ContactsTable,
          Contact,
          $$ContactsTableFilterComposer,
          $$ContactsTableOrderingComposer,
          $$ContactsTableAnnotationComposer,
          $$ContactsTableCreateCompanionBuilder,
          $$ContactsTableUpdateCompanionBuilder,
          (Contact, BaseReferences<_$AppDatabase, $ContactsTable, Contact>),
          Contact,
          PrefetchHooks Function()
        > {
  $$ContactsTableTableManager(_$AppDatabase db, $ContactsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ContactsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ContactsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ContactsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> fingerprint = const Value.absent(),
                Value<Uint8List> ed25519Pub = const Value.absent(),
                Value<Uint8List> x25519Pub = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<bool> verified = const Value.absent(),
                Value<int> lastSeenAt = const Value.absent(),
                Value<int?> keyChangedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ContactsCompanion(
                fingerprint: fingerprint,
                ed25519Pub: ed25519Pub,
                x25519Pub: x25519Pub,
                displayName: displayName,
                verified: verified,
                lastSeenAt: lastSeenAt,
                keyChangedAt: keyChangedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String fingerprint,
                required Uint8List ed25519Pub,
                required Uint8List x25519Pub,
                required String displayName,
                Value<bool> verified = const Value.absent(),
                required int lastSeenAt,
                Value<int?> keyChangedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ContactsCompanion.insert(
                fingerprint: fingerprint,
                ed25519Pub: ed25519Pub,
                x25519Pub: x25519Pub,
                displayName: displayName,
                verified: verified,
                lastSeenAt: lastSeenAt,
                keyChangedAt: keyChangedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ContactsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ContactsTable,
      Contact,
      $$ContactsTableFilterComposer,
      $$ContactsTableOrderingComposer,
      $$ContactsTableAnnotationComposer,
      $$ContactsTableCreateCompanionBuilder,
      $$ContactsTableUpdateCompanionBuilder,
      (Contact, BaseReferences<_$AppDatabase, $ContactsTable, Contact>),
      Contact,
      PrefetchHooks Function()
    >;
typedef $$ConversationsTableCreateCompanionBuilder =
    ConversationsCompanion Function({
      required String id,
      required String kind,
      Value<String?> contactId,
      Value<int> rowid,
    });
typedef $$ConversationsTableUpdateCompanionBuilder =
    ConversationsCompanion Function({
      Value<String> id,
      Value<String> kind,
      Value<String?> contactId,
      Value<int> rowid,
    });

class $$ConversationsTableFilterComposer
    extends Composer<_$AppDatabase, $ConversationsTable> {
  $$ConversationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contactId => $composableBuilder(
    column: $table.contactId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ConversationsTableOrderingComposer
    extends Composer<_$AppDatabase, $ConversationsTable> {
  $$ConversationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contactId => $composableBuilder(
    column: $table.contactId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ConversationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ConversationsTable> {
  $$ConversationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get contactId =>
      $composableBuilder(column: $table.contactId, builder: (column) => column);
}

class $$ConversationsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ConversationsTable,
          Conversation,
          $$ConversationsTableFilterComposer,
          $$ConversationsTableOrderingComposer,
          $$ConversationsTableAnnotationComposer,
          $$ConversationsTableCreateCompanionBuilder,
          $$ConversationsTableUpdateCompanionBuilder,
          (
            Conversation,
            BaseReferences<_$AppDatabase, $ConversationsTable, Conversation>,
          ),
          Conversation,
          PrefetchHooks Function()
        > {
  $$ConversationsTableTableManager(_$AppDatabase db, $ConversationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ConversationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ConversationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ConversationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String?> contactId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ConversationsCompanion(
                id: id,
                kind: kind,
                contactId: contactId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String kind,
                Value<String?> contactId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ConversationsCompanion.insert(
                id: id,
                kind: kind,
                contactId: contactId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ConversationsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ConversationsTable,
      Conversation,
      $$ConversationsTableFilterComposer,
      $$ConversationsTableOrderingComposer,
      $$ConversationsTableAnnotationComposer,
      $$ConversationsTableCreateCompanionBuilder,
      $$ConversationsTableUpdateCompanionBuilder,
      (
        Conversation,
        BaseReferences<_$AppDatabase, $ConversationsTable, Conversation>,
      ),
      Conversation,
      PrefetchHooks Function()
    >;
typedef $$MessagesTableCreateCompanionBuilder =
    MessagesCompanion Function({
      required String id,
      required String conversationId,
      required String senderId,
      required String kind,
      Value<String?> body,
      Value<String?> fileId,
      required String status,
      required int createdAt,
      Value<int?> deliveredAt,
      Value<String?> caption,
      Value<int> rowid,
    });
typedef $$MessagesTableUpdateCompanionBuilder =
    MessagesCompanion Function({
      Value<String> id,
      Value<String> conversationId,
      Value<String> senderId,
      Value<String> kind,
      Value<String?> body,
      Value<String?> fileId,
      Value<String> status,
      Value<int> createdAt,
      Value<int?> deliveredAt,
      Value<String?> caption,
      Value<int> rowid,
    });

class $$MessagesTableFilterComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get senderId => $composableBuilder(
    column: $table.senderId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fileId => $composableBuilder(
    column: $table.fileId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get deliveredAt => $composableBuilder(
    column: $table.deliveredAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get caption => $composableBuilder(
    column: $table.caption,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get senderId => $composableBuilder(
    column: $table.senderId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fileId => $composableBuilder(
    column: $table.fileId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deliveredAt => $composableBuilder(
    column: $table.deliveredAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get caption => $composableBuilder(
    column: $table.caption,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get senderId =>
      $composableBuilder(column: $table.senderId, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<String> get fileId =>
      $composableBuilder(column: $table.fileId, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get deliveredAt => $composableBuilder(
    column: $table.deliveredAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get caption =>
      $composableBuilder(column: $table.caption, builder: (column) => column);
}

class $$MessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MessagesTable,
          Message,
          $$MessagesTableFilterComposer,
          $$MessagesTableOrderingComposer,
          $$MessagesTableAnnotationComposer,
          $$MessagesTableCreateCompanionBuilder,
          $$MessagesTableUpdateCompanionBuilder,
          (Message, BaseReferences<_$AppDatabase, $MessagesTable, Message>),
          Message,
          PrefetchHooks Function()
        > {
  $$MessagesTableTableManager(_$AppDatabase db, $MessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<String> senderId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String?> body = const Value.absent(),
                Value<String?> fileId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int?> deliveredAt = const Value.absent(),
                Value<String?> caption = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MessagesCompanion(
                id: id,
                conversationId: conversationId,
                senderId: senderId,
                kind: kind,
                body: body,
                fileId: fileId,
                status: status,
                createdAt: createdAt,
                deliveredAt: deliveredAt,
                caption: caption,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String conversationId,
                required String senderId,
                required String kind,
                Value<String?> body = const Value.absent(),
                Value<String?> fileId = const Value.absent(),
                required String status,
                required int createdAt,
                Value<int?> deliveredAt = const Value.absent(),
                Value<String?> caption = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MessagesCompanion.insert(
                id: id,
                conversationId: conversationId,
                senderId: senderId,
                kind: kind,
                body: body,
                fileId: fileId,
                status: status,
                createdAt: createdAt,
                deliveredAt: deliveredAt,
                caption: caption,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MessagesTable,
      Message,
      $$MessagesTableFilterComposer,
      $$MessagesTableOrderingComposer,
      $$MessagesTableAnnotationComposer,
      $$MessagesTableCreateCompanionBuilder,
      $$MessagesTableUpdateCompanionBuilder,
      (Message, BaseReferences<_$AppDatabase, $MessagesTable, Message>),
      Message,
      PrefetchHooks Function()
    >;
typedef $$FilesTableCreateCompanionBuilder =
    FilesCompanion Function({
      required String id,
      required String name,
      required String mime,
      required int size,
      required String sha256,
      Value<String?> localPath,
      required String direction,
      required String state,
      Value<int> bytesTransferred,
      Value<int?> durationMs,
      Value<bool> viewOnce,
      Value<int?> viewedAt,
      Value<int> rowid,
    });
typedef $$FilesTableUpdateCompanionBuilder =
    FilesCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> mime,
      Value<int> size,
      Value<String> sha256,
      Value<String?> localPath,
      Value<String> direction,
      Value<String> state,
      Value<int> bytesTransferred,
      Value<int?> durationMs,
      Value<bool> viewOnce,
      Value<int?> viewedAt,
      Value<int> rowid,
    });

class $$FilesTableFilterComposer extends Composer<_$AppDatabase, $FilesTable> {
  $$FilesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mime => $composableBuilder(
    column: $table.mime,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get direction => $composableBuilder(
    column: $table.direction,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bytesTransferred => $composableBuilder(
    column: $table.bytesTransferred,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get viewOnce => $composableBuilder(
    column: $table.viewOnce,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get viewedAt => $composableBuilder(
    column: $table.viewedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$FilesTableOrderingComposer
    extends Composer<_$AppDatabase, $FilesTable> {
  $$FilesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mime => $composableBuilder(
    column: $table.mime,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get direction => $composableBuilder(
    column: $table.direction,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bytesTransferred => $composableBuilder(
    column: $table.bytesTransferred,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get viewOnce => $composableBuilder(
    column: $table.viewOnce,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get viewedAt => $composableBuilder(
    column: $table.viewedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$FilesTableAnnotationComposer
    extends Composer<_$AppDatabase, $FilesTable> {
  $$FilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get mime =>
      $composableBuilder(column: $table.mime, builder: (column) => column);

  GeneratedColumn<int> get size =>
      $composableBuilder(column: $table.size, builder: (column) => column);

  GeneratedColumn<String> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<String> get direction =>
      $composableBuilder(column: $table.direction, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<int> get bytesTransferred => $composableBuilder(
    column: $table.bytesTransferred,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get viewOnce =>
      $composableBuilder(column: $table.viewOnce, builder: (column) => column);

  GeneratedColumn<int> get viewedAt =>
      $composableBuilder(column: $table.viewedAt, builder: (column) => column);
}

class $$FilesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $FilesTable,
          FileRow,
          $$FilesTableFilterComposer,
          $$FilesTableOrderingComposer,
          $$FilesTableAnnotationComposer,
          $$FilesTableCreateCompanionBuilder,
          $$FilesTableUpdateCompanionBuilder,
          (FileRow, BaseReferences<_$AppDatabase, $FilesTable, FileRow>),
          FileRow,
          PrefetchHooks Function()
        > {
  $$FilesTableTableManager(_$AppDatabase db, $FilesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$FilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$FilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FilesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> mime = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<String> sha256 = const Value.absent(),
                Value<String?> localPath = const Value.absent(),
                Value<String> direction = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int> bytesTransferred = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                Value<bool> viewOnce = const Value.absent(),
                Value<int?> viewedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FilesCompanion(
                id: id,
                name: name,
                mime: mime,
                size: size,
                sha256: sha256,
                localPath: localPath,
                direction: direction,
                state: state,
                bytesTransferred: bytesTransferred,
                durationMs: durationMs,
                viewOnce: viewOnce,
                viewedAt: viewedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String mime,
                required int size,
                required String sha256,
                Value<String?> localPath = const Value.absent(),
                required String direction,
                required String state,
                Value<int> bytesTransferred = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                Value<bool> viewOnce = const Value.absent(),
                Value<int?> viewedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FilesCompanion.insert(
                id: id,
                name: name,
                mime: mime,
                size: size,
                sha256: sha256,
                localPath: localPath,
                direction: direction,
                state: state,
                bytesTransferred: bytesTransferred,
                durationMs: durationMs,
                viewOnce: viewOnce,
                viewedAt: viewedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$FilesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $FilesTable,
      FileRow,
      $$FilesTableFilterComposer,
      $$FilesTableOrderingComposer,
      $$FilesTableAnnotationComposer,
      $$FilesTableCreateCompanionBuilder,
      $$FilesTableUpdateCompanionBuilder,
      (FileRow, BaseReferences<_$AppDatabase, $FilesTable, FileRow>),
      FileRow,
      PrefetchHooks Function()
    >;
typedef $$ForwardQueueRowsTableCreateCompanionBuilder =
    ForwardQueueRowsCompanion Function({
      required String packetId,
      required String recipientId,
      required Uint8List packetBytes,
      required int queuedAt,
      required int expiresAt,
      Value<int> rowid,
    });
typedef $$ForwardQueueRowsTableUpdateCompanionBuilder =
    ForwardQueueRowsCompanion Function({
      Value<String> packetId,
      Value<String> recipientId,
      Value<Uint8List> packetBytes,
      Value<int> queuedAt,
      Value<int> expiresAt,
      Value<int> rowid,
    });

class $$ForwardQueueRowsTableFilterComposer
    extends Composer<_$AppDatabase, $ForwardQueueRowsTable> {
  $$ForwardQueueRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get packetId => $composableBuilder(
    column: $table.packetId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recipientId => $composableBuilder(
    column: $table.recipientId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get packetBytes => $composableBuilder(
    column: $table.packetBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get queuedAt => $composableBuilder(
    column: $table.queuedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ForwardQueueRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $ForwardQueueRowsTable> {
  $$ForwardQueueRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get packetId => $composableBuilder(
    column: $table.packetId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recipientId => $composableBuilder(
    column: $table.recipientId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get packetBytes => $composableBuilder(
    column: $table.packetBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get queuedAt => $composableBuilder(
    column: $table.queuedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ForwardQueueRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ForwardQueueRowsTable> {
  $$ForwardQueueRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get packetId =>
      $composableBuilder(column: $table.packetId, builder: (column) => column);

  GeneratedColumn<String> get recipientId => $composableBuilder(
    column: $table.recipientId,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get packetBytes => $composableBuilder(
    column: $table.packetBytes,
    builder: (column) => column,
  );

  GeneratedColumn<int> get queuedAt =>
      $composableBuilder(column: $table.queuedAt, builder: (column) => column);

  GeneratedColumn<int> get expiresAt =>
      $composableBuilder(column: $table.expiresAt, builder: (column) => column);
}

class $$ForwardQueueRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ForwardQueueRowsTable,
          ForwardQueueRow,
          $$ForwardQueueRowsTableFilterComposer,
          $$ForwardQueueRowsTableOrderingComposer,
          $$ForwardQueueRowsTableAnnotationComposer,
          $$ForwardQueueRowsTableCreateCompanionBuilder,
          $$ForwardQueueRowsTableUpdateCompanionBuilder,
          (
            ForwardQueueRow,
            BaseReferences<
              _$AppDatabase,
              $ForwardQueueRowsTable,
              ForwardQueueRow
            >,
          ),
          ForwardQueueRow,
          PrefetchHooks Function()
        > {
  $$ForwardQueueRowsTableTableManager(
    _$AppDatabase db,
    $ForwardQueueRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ForwardQueueRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ForwardQueueRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ForwardQueueRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> packetId = const Value.absent(),
                Value<String> recipientId = const Value.absent(),
                Value<Uint8List> packetBytes = const Value.absent(),
                Value<int> queuedAt = const Value.absent(),
                Value<int> expiresAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ForwardQueueRowsCompanion(
                packetId: packetId,
                recipientId: recipientId,
                packetBytes: packetBytes,
                queuedAt: queuedAt,
                expiresAt: expiresAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String packetId,
                required String recipientId,
                required Uint8List packetBytes,
                required int queuedAt,
                required int expiresAt,
                Value<int> rowid = const Value.absent(),
              }) => ForwardQueueRowsCompanion.insert(
                packetId: packetId,
                recipientId: recipientId,
                packetBytes: packetBytes,
                queuedAt: queuedAt,
                expiresAt: expiresAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ForwardQueueRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ForwardQueueRowsTable,
      ForwardQueueRow,
      $$ForwardQueueRowsTableFilterComposer,
      $$ForwardQueueRowsTableOrderingComposer,
      $$ForwardQueueRowsTableAnnotationComposer,
      $$ForwardQueueRowsTableCreateCompanionBuilder,
      $$ForwardQueueRowsTableUpdateCompanionBuilder,
      (
        ForwardQueueRow,
        BaseReferences<_$AppDatabase, $ForwardQueueRowsTable, ForwardQueueRow>,
      ),
      ForwardQueueRow,
      PrefetchHooks Function()
    >;
typedef $$SeenPacketsTableCreateCompanionBuilder =
    SeenPacketsCompanion Function({
      required String messageId,
      required int seenAt,
      Value<int> rowid,
    });
typedef $$SeenPacketsTableUpdateCompanionBuilder =
    SeenPacketsCompanion Function({
      Value<String> messageId,
      Value<int> seenAt,
      Value<int> rowid,
    });

class $$SeenPacketsTableFilterComposer
    extends Composer<_$AppDatabase, $SeenPacketsTable> {
  $$SeenPacketsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seenAt => $composableBuilder(
    column: $table.seenAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SeenPacketsTableOrderingComposer
    extends Composer<_$AppDatabase, $SeenPacketsTable> {
  $$SeenPacketsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seenAt => $composableBuilder(
    column: $table.seenAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SeenPacketsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SeenPacketsTable> {
  $$SeenPacketsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get messageId =>
      $composableBuilder(column: $table.messageId, builder: (column) => column);

  GeneratedColumn<int> get seenAt =>
      $composableBuilder(column: $table.seenAt, builder: (column) => column);
}

class $$SeenPacketsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SeenPacketsTable,
          SeenPacket,
          $$SeenPacketsTableFilterComposer,
          $$SeenPacketsTableOrderingComposer,
          $$SeenPacketsTableAnnotationComposer,
          $$SeenPacketsTableCreateCompanionBuilder,
          $$SeenPacketsTableUpdateCompanionBuilder,
          (
            SeenPacket,
            BaseReferences<_$AppDatabase, $SeenPacketsTable, SeenPacket>,
          ),
          SeenPacket,
          PrefetchHooks Function()
        > {
  $$SeenPacketsTableTableManager(_$AppDatabase db, $SeenPacketsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SeenPacketsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SeenPacketsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SeenPacketsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> messageId = const Value.absent(),
                Value<int> seenAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SeenPacketsCompanion(
                messageId: messageId,
                seenAt: seenAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String messageId,
                required int seenAt,
                Value<int> rowid = const Value.absent(),
              }) => SeenPacketsCompanion.insert(
                messageId: messageId,
                seenAt: seenAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SeenPacketsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SeenPacketsTable,
      SeenPacket,
      $$SeenPacketsTableFilterComposer,
      $$SeenPacketsTableOrderingComposer,
      $$SeenPacketsTableAnnotationComposer,
      $$SeenPacketsTableCreateCompanionBuilder,
      $$SeenPacketsTableUpdateCompanionBuilder,
      (
        SeenPacket,
        BaseReferences<_$AppDatabase, $SeenPacketsTable, SeenPacket>,
      ),
      SeenPacket,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$ContactsTableTableManager get contacts =>
      $$ContactsTableTableManager(_db, _db.contacts);
  $$ConversationsTableTableManager get conversations =>
      $$ConversationsTableTableManager(_db, _db.conversations);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$FilesTableTableManager get files =>
      $$FilesTableTableManager(_db, _db.files);
  $$ForwardQueueRowsTableTableManager get forwardQueueRows =>
      $$ForwardQueueRowsTableTableManager(_db, _db.forwardQueueRows);
  $$SeenPacketsTableTableManager get seenPackets =>
      $$SeenPacketsTableTableManager(_db, _db.seenPackets);
}
