import 'dart:convert';

String chatSessionKey(Map session) => jsonEncode([
      for (final field in [
        'instance_id',
        'assistant_id',
        'account_id',
        'conversation_id',
        'device_id'
      ])
        session[field]
    ]);
