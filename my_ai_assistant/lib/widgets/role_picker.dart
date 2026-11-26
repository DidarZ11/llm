import 'package:flutter/material.dart';

import '../models/ai_role.dart';

/// Нижняя панель выбора роли AI-помощника.
Future<AiRole?> showRolePicker(BuildContext context, AiRole current) {
  return showModalBottomSheet<AiRole>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Выберите роль помощника', style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final role in AiRole.all)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: role.color.withValues(alpha: 0.15),
                child: Icon(role.icon, color: role.color),
              ),
              title: Text(role.name),
              subtitle: Text(role.description),
              trailing: role.id == current.id ? Icon(Icons.check_circle, color: role.color) : null,
              onTap: () => Navigator.pop(context, role),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
