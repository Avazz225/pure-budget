import 'package:flutter/material.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/pages/category_editor.dart';

Future<void> addCategory(BuildContext context, List<BankAccount> bankAccounts) => showCategoryEditor(context);
