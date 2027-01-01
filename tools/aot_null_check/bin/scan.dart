// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// Lists the places where the release compiler may read a value through null
// before the check that it isn't null: dev-notes/aot-null-check.md.
//
//   cd tools/aot_null_check && dart pub get
//   dart run bin/scan.dart ../../lib
//
// `A` = two fields deep (closes the app on iPhone, computers and 32-bit
// Android), `B` = a getter or method that may be. About 35 s for lib/.
// Exit code 1 when there is an `A/loop` (`forEach` is one); a `closure` is any
// other inner function handed to a call.
import 'dart:io';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';

bool isLoop(AstNode n) =>
    n is ForStatement ||
    n is WhileStatement ||
    n is DoStatement ||
    n is ForElement;

class V extends RecursiveAstVisitor<void> {
  V(this.r, this.out);
  final ResolvedUnitResult r;
  final List<String> out;
  final captured = <Element>{};
  final declared = <Element, AstNode>{};

  Element? canon(Element? e) => e is PropertyAccessorElement ? e.variable : e;

  void check(AstNode node, Expression root, String kind) {
    final e = canon(root is SimpleIdentifier
        ? root.element
        : root is PropertyAccess && root.target is ThisExpression
            ? root.propertyName.element
            : null);
    if (e is! VariableElement || !e.isFinal || e.isConst) return;
    if (e.type.nullabilitySuffix == NullabilitySuffix.none) return;
    final field =
        e is FieldElement && !e.isStatic && (e.name ?? '').startsWith('_');
    final local = e is LocalVariableElement && captured.contains(e);
    if (!field && !local) return;
    // Outwards: loops and closures, up to where the variable lives.
    AstNode? loop;
    String how = '';
    for (AstNode? p = node.parent; p != null; p = p.parent) {
      if (isLoop(p)) {
        loop = p;
        how = 'loop';
      } else if (p is FunctionExpression && p.parent is ArgumentList) {
        final call = p.parent!.parent;
        loop ??= p;
        if (call is MethodInvocation && call.methodName.name == 'forEach') {
          how = 'loop';
        } else if (how.isEmpty) {
          how = 'closure';
        }
        if (field) continue;
      }
      // Made anew on each turn of the loop: nothing to read before it.
      if (loop != null && within(declared[e], loop)) return;
      if (loop != null && hasCheck(loop, e)) {
        final at = r.lineInfo.getLocation(node.offset);
        out.add(
            '$kind/$how/${field ? 'field' : 'local'} ${r.path.split('lib').last}:${at.lineNumber}: ${node.toSource().replaceAll('\n', ' ')}');
        return;
      }
      if (p is FunctionBody && p.parent is! FunctionExpression) break;
    }
  }

  bool within(AstNode? n, AstNode loop) {
    for (AstNode? p = n; p != null; p = p.parent) {
      if (p == loop) return true;
    }
    return false;
  }

  bool hasCheck(AstNode loop, Element e) {
    final f = _Check((x) => canon(x) == e);
    loop.accept(f);
    return f.found;
  }

  // x.a.b / x.a.m() with a a final field; x.g / x.m() with g no plain field.
  void access(AstNode node, Expression root, SimpleIdentifier name) {
    final m = name.element;
    final v = m is PropertyAccessorElement ? m.variable : null;
    final plain = v is FieldElement && !v.isOriginGetterSetter && v.isFinal;
    if (plain) {
      final p = node.parent;
      final deeper = (p is PropertyAccess && p.target == node) ||
          (p is MethodInvocation && p.target == node) ||
          (p is IndexExpression && p.target == node);
      if (deeper) check(p!, root, 'A');
    } else if (v is! FieldElement || v.isOriginGetterSetter) {
      check(node, root, 'B');
    }
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier n) {
    access(n, n.prefix, n.identifier);
    super.visitPrefixedIdentifier(n);
  }

  @override
  void visitPropertyAccess(PropertyAccess n) {
    if (n.target != null && n.operator.type == TokenType.PERIOD)
      access(n, n.target!, n.propertyName);
    super.visitPropertyAccess(n);
  }

  @override
  void visitMethodInvocation(MethodInvocation n) {
    if (n.target != null && n.operator?.type == TokenType.PERIOD)
      check(n, n.target!, 'B');
    super.visitMethodInvocation(n);
  }
}

class _Check extends RecursiveAstVisitor<void> {
  _Check(this.same);
  final bool Function(Element?) same;
  bool found = false;
  bool isIt(Expression e) => same(e is SimpleIdentifier
      ? e.element
      : e is PropertyAccess && e.target is ThisExpression
          ? e.propertyName.element
          : null);
  @override
  void visitBinaryExpression(BinaryExpression n) {
    if ((n.operator.type == TokenType.BANG_EQ ||
            n.operator.type == TokenType.EQ_EQ) &&
        ((n.rightOperand is NullLiteral && isIt(n.leftOperand)) ||
            (n.leftOperand is NullLiteral && isIt(n.rightOperand))))
      found = true;
    super.visitBinaryExpression(n);
  }
}

/// Locals used in another function than their own.
class _Captured extends RecursiveAstVisitor<void> {
  _Captured(this.set, this.at);
  final Set<Element> set;
  final Map<Element, AstNode> at;
  final decl = <Element, AstNode?>{};
  AstNode? fn(AstNode n) {
    for (AstNode? p = n.parent; p != null; p = p.parent) {
      if (p is FunctionBody) return p;
    }
    return null;
  }

  @override
  void visitVariableDeclaration(VariableDeclaration n) {
    final e = n.declaredFragment?.element;
    if (e != null) {
      decl[e] = fn(n);
      at[e] = n;
    }
    super.visitVariableDeclaration(n);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier n) {
    final e = n.element;
    if (e is LocalVariableElement && decl.containsKey(e) && decl[e] != fn(n))
      set.add(e);
  }
}

Future<void> main(List<String> a) async {
  final c = AnalysisContextCollection(includedPaths: [
    Directory(a[0])
        .absolute
        .uri
        .normalizePath()
        .toFilePath()
        .replaceFirst(RegExp(r'[\\/]$'), '')
  ]);
  final out = <String>[];
  var n = 0;
  for (final ctx in c.contexts) {
    for (final f in ctx.contextRoot.analyzedFiles()) {
      if (!f.endsWith('.dart')) continue;
      final r = await ctx.currentSession.getResolvedUnit(f);
      if (r is! ResolvedUnitResult) continue;
      n++;
      final v = V(r, out);
      r.unit.accept(_Captured(v.captured, v.declared));
      r.unit.accept(v);
    }
  }
  final found = out.toSet().toList()..sort();
  found.forEach(print);
  print('$n files');
  exit(found.any((l) => l.startsWith('A/loop')) ? 1 : 0);
}
