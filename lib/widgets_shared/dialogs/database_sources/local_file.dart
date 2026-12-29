import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';

Padding localFile (BuildContext context, BudgetState budgetState, Function handlePathSet) {
  final TextEditingController controller = TextEditingController();

  void openFilePicker() async {
    // A content URI, as its successor returns on Android, cannot be synced to.
    // ignore: deprecated_member_use
    final selectedPath = await FilePicker.getDirectoryPath();
    if (selectedPath != null) await handlePathSet(selectedPath);
  }
  
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: I18n.translate("selectOrEnterSharedPath"),
            ),
            onChanged: (selectedPath) {
              controller.text = selectedPath;
            },
            onSubmitted: (selectedPath) async {
              if (selectedPath.trim().isNotEmpty) await handlePathSet(selectedPath.trim());
            },
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: openFilePicker,
          icon: Icon(Icons.folder_rounded, semanticLabel: I18n.translate("browse"),),
        ),
      ],
    )
  );
}