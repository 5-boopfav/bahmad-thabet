import 'dart:math';

/// ممثل اللاعب على اللوحة: 0 = فارغ، 1 = اللاعب البشري، 2 = الكمبيوتر
class ThabetMove {
  final int from; // -1 في حالة الرص
  final int to;
  const ThabetMove({this.from = -1, required this.to});
}

class ThabetMasterAI {
  static const int empty = 0;
  static const int human = 1;
  static const int ai = 2;

  /// الجيران المتصلون بخط مباشر لكل نقطة من الـ 24
  static const List<List<int>> neighbors = [
    [1, 7],             // 0
    [0, 2, 9],          // 1
    [1, 3],             // 2
    [2, 4, 11],         // 3
    [3, 5],             // 4
    [4, 6, 13],         // 5
    [5, 7],             // 6
    [6, 0, 15],         // 7
    [9, 15],            // 8
    [8, 10, 1, 17],     // 9  (تقاطع رباعي)
    [9, 11],            // 10
    [10, 12, 3, 19],    // 11 (تقاطع رباعي)
    [11, 13],           // 12
    [12, 14, 5, 21],    // 13 (تقاطع رباعي)
    [13, 15],           // 14
    [14, 8, 7, 23],     // 15 (تقاطع رباعي)
    [17, 23],           // 16
    [16, 18, 9],        // 17
    [17, 19],           // 18
    [18, 20, 11],       // 19
    [19, 21],           // 20
    [20, 22, 13],       // 21
    [21, 23],           // 22
    [22, 16, 15],       // 23
  ];

  /// جميع خطوط الثبّت الـ 16 الممكنة على اللوحة
  static const List<List<int>> mills = [
    // المربع الخارجي
    [0, 1, 2], [2, 3, 4], [4, 5, 6], [6, 7, 0],
    // المربع الأوسط
    [8, 9, 10], [10, 11, 12], [12, 13, 14], [14, 15, 8],
    // المربع الداخلي
    [16, 17, 18], [18, 19, 20], [20, 21, 22], [22, 23, 16],
    // الخطوط المتقاطعة الوسطى
    [1, 9, 17], [3, 11, 19], [5, 13, 21], [7, 15, 23],
  ];

  /// تشكيلات «الربعة» (الخطة ج): [النقطة الوسطى، الجيران الأربعة المحيطون بها]
  static const List<List<int>> rabaaPatterns = [
    [9, 8, 10, 1, 17],
    [11, 10, 12, 3, 19],
    [13, 12, 14, 5, 21],
    [15, 14, 8, 7, 23],
  ];

  /// فحص هل تشكّل النقطة [pos] ثبّتاً للاعب [player]
  bool isMill(List<int> board, int pos, int player) {
    if (pos < 0 || pos >= 24) return false;
    for (final line in mills) {
      if (line.contains(pos)) {
        if (board[line[0]] == player &&
            board[line[1]] == player &&
            board[line[2]] == player) {
          return true;
        }
      }
    }
    return false;
  }

  /// عدد الحركات القانونية المتاحة للاعب
  int countLegalMoves(List<int> board, int player) {
    int count = 0;
    for (int i = 0; i < 24; i++) {
      if (board[i] == player) {
        for (final n in neighbors[i]) {
          if (board[n] == empty) count++;
        }
      }
    }
    return count;
  }

  /// عدد القطع المستقلة القادرة على الحركة (لمنع الحصار في قطعة واحدة ذهاباً وإياباً - الخطة ب)
  int countMobilePieces(List<int> board, int player) {
    int mobile = 0;
    for (int i = 0; i < 24; i++) {
      if (board[i] == player) {
        if (neighbors[i].any((n) => board[n] == empty)) {
          mobile++;
        }
      }
    }
    return mobile;
  }

  /// تقييم «الدوّار» الذي يصعب كسره وقابل للتعويض (أخطر استراتيجية لحسم اللعبة)
  int evaluateDawar(List<int> board, int player) {
    int dawarScore = 0;
    for (int i = 0; i < 24; i++) {
      if (board[i] != player) continue;
      if (isMill(board, i, player)) {
        for (final target in neighbors[i]) {
          if (board[target] == empty) {
            final sim = List<int>.from(board);
            sim[i] = empty;
            sim[target] = player;
            if (isMill(sim, target, player)) {
              dawarScore += 1050;
              // قياس إمكانية التعويض: وجود أحجار داعمة قريبة يعوّض أي قطعة يأكلها الخصم
              int supportCount = neighbors[target]
                  .where((n) => board[n] == player)
                  .length;
              int adjacentMills = 0;
              for (final line in mills) {
                if (line.contains(target) || line.contains(i)) {
                  int mine = line.where((p) => board[p] == player).length;
                  int opp = line.where((p) => board[p] != empty && board[p] != player).length;
                  if (mine >= 2 && opp == 0) adjacentMills++;
                }
              }
              dawarScore += (supportCount * 200) + (adjacentMills * 220);
            }
          }
        }
      }
    }
    return dawarScore;
  }

  /// تقييم «الربعة» (الخطة ج): بناء ربعة + استمرار التهديد بعد أكل المنتصف + منع ربعة الخصم
  int evaluateRabaa(List<int> board, int player, int opponent, {bool isPlacement = false}) {
    int score = 0;
    for (final p in rabaaPatterns) {
      final center = p[0];
      final arms = p.sublist(1);

      int myArms = arms.where((pos) => board[pos] == player).length;
      int oppArms = arms.where((pos) => board[pos] == opponent).length;

      // بناء ربعة للكمبيوتر
      if (myArms == 4) {
        score += 460;
        // إذا كان المنتصف فارغاً أو للخصم، يبقى التهديد بالثبّت مستمراً حتى لو أكل الخصم قطعة
        if (board[center] == empty || board[center] == opponent) {
          score += 300;
        }
      } else if (myArms == 3 && oppArms == 0) {
        score += 190;
      }

      // منع الخصم من تكوين ربعة (مشدّد أثناء الرص وفي اللعب العام)
      final placementMultiplier = isPlacement ? 1.45 : 1.0;
      if (oppArms == 4) {
        score -= (620 * placementMultiplier).round();
      } else if (oppArms == 3 && myArms == 0) {
        score -= (280 * placementMultiplier).round();
      } else if (oppArms == 2 && myArms == 0 && isPlacement) {
        // رصد مبكر أثناء الرص لمنع اقتراب الخصم من تكوين ربعة
        score -= 130;
      }
    }
    return score;
  }

  /// فحص هل يستطيع الخصم تكوين ثبّت في نقلة واحدة قادمة
  bool opponentThreatensMillNextTurn(List<int> board, bool isPlacementPhase) {
    if (isPlacementPhase) {
      for (int i = 0; i < 24; i++) {
        if (board[i] == empty) {
          final sim = List<int>.from(board)..[i] = human;
          if (isMill(sim, i, human)) return true;
        }
      }
    } else {
      for (int i = 0; i < 24; i++) {
        if (board[i] == human) {
          for (final n in neighbors[i]) {
            if (board[n] == empty) {
              final sim = List<int>.from(board)
                ..[i] = empty
                ..[n] = human;
              if (isMill(sim, n, human)) return true;
            }
          }
        }
      }
    }
    return false;
  }

  /// تقييم شامل للوحة يجمع الأخطاء 1 و2 + الدوّار + الخطط أ، ب، ج
  int evaluateBoard(List<int> board, bool isPlacementPhase) {
    final aiCount = board.where((c) => c == ai).length;
    final humanCount = board.where((c) => c == human).length;

    if (!isPlacementPhase) {
      if (humanCount <= 2 || countLegalMoves(board, human) == 0) {
        return 100000;
      }
      if (aiCount <= 2 || countLegalMoves(board, ai) == 0) {
        return -100000;
      }
    }

    int score = 0;

    // 1. الهدف الأولي: التفوق في أكل قطع الخصم وحماية مكاسب ما بعد الرص (الأخطاء 1 و2)
    score += (aiCount - humanCount) * 360;

    // 2. أخطر استراتيجية: الدوّار الذي يصعب كسره وقابل للتعويض
    score += evaluateDawar(board, ai);
    score -= (evaluateDawar(board, human) * 1.4).round();

    // 3. الخطة ج: الربعة + منع ربعة الخصم
    score += evaluateRabaa(board, ai, human, isPlacement: isPlacementPhase);

    // 4. الخطة أ + ب: الحصار وتقييد الخصم ومنع انحصار الكمبيوتر في حركة واحدة
    final aiMoves = countLegalMoves(board, ai);
    final humanMoves = countLegalMoves(board, human);
    final aiMobilePieces = countMobilePieces(board, ai);

    score += aiMoves * 25;
    score -= humanMoves * 38;

    if (!isPlacementPhase && aiMobilePieces <= 1) {
      score -= 1600;
    }

    // 5. مراقبة تمدّد أحجار الخصم وثبّتاته مبكراً
    for (final line in mills) {
      int a = 0, h = 0, e = 0;
      for (final idx in line) {
        if (board[idx] == ai) a++;
        else if (board[idx] == human) h++;
        else e++;
      }
      if (a == 3) score += 300;
      else if (a == 2 && e == 1) score += 120;

      if (h == 3) score -= 320;
      else if (h == 2 && e == 1) score -= 145;
    }

    // التقاطعات المركزية
    for (final hub in [9, 11, 13, 15]) {
      if (board[hub] == ai) score += 40;
      if (board[hub] == human) score -= 40;
    }

    return score;
  }

  /// --------------------------------------------------------------------------
  /// 1) اختيار نقطة الرص (الخطة ب: إجبار الخصم على حصر خطته + الخطة ج: منع ربعة الخصم في الرص)
  /// --------------------------------------------------------------------------
  int chooseBestPlacement(List<int> board) {
    int bestPos = -1;
    int bestScore = -9999999;

    for (int i = 0; i < 24; i++) {
      if (board[i] != empty) continue;

      final sim = List<int>.from(board)..[i] = ai;
      int score = evaluateBoard(sim, true);

      if (isMill(sim, i, ai)) {
        score += 480;
      }

      final oppTest = List<int>.from(board)..[i] = human;
      if (isMill(oppTest, i, human)) {
        score += 440;
      }

      // الخطة ب: تجنّب الطُعم الذي يفتح للخصم دوّاراً، ودفع الخصم لحصر خطته بنفسه
      if (evaluateDawar(oppTest, human) > evaluateDawar(board, human)) {
        final emptyNeighbors = neighbors[i].where((n) => board[n] == empty).length;
        if (emptyNeighbors <= 1) {
          score -= 280;
        }
      }

      // تفضيل المواضع التي تُضيّق خيارات الخصم وتدفعه لوضع حجره في موضع يحاصر خطته
      final humanMovesBefore = countLegalMoves(board, human);
      final humanMovesAfter = countLegalMoves(sim, human);
      if (humanMovesAfter < humanMovesBefore) {
        score += (humanMovesBefore - humanMovesAfter) * 45;
      }

      score += _minimaxPlacement(sim, 2, -9999999, 9999999, false);

      if (score > bestScore) {
        bestScore = score;
        bestPos = i;
      }
    }
    return bestPos;
  }

  int _minimaxPlacement(
      List<int> board, int depth, int alpha, int beta, bool isMaximizing) {
    if (depth == 0 || !board.contains(empty)) {
      return evaluateBoard(board, true);
    }

    if (isMaximizing) {
      int maxEval = -9999999;
      for (int i = 0; i < 24; i++) {
        if (board[i] == empty) {
          final sim = List<int>.from(board)..[i] = ai;
          final eval = _minimaxPlacement(sim, depth - 1, alpha, beta, false);
          maxEval = max(maxEval, eval);
          alpha = max(alpha, eval);
          if (beta <= alpha) break;
        }
      }
      return maxEval;
    } else {
      int minEval = 9999999;
      for (int i = 0; i < 24; i++) {
        if (board[i] == empty) {
          final sim = List<int>.from(board)..[i] = human;
          final eval = _minimaxPlacement(sim, depth - 1, alpha, beta, true);
          minEval = min(minEval, eval);
          beta = min(beta, eval);
          if (beta <= alpha) break;
        }
      }
      return minEval;
    }
  }

  /// --------------------------------------------------------------------------
  /// 2) اختيار قطعة الإزالة (الخطة ب + الخطة ج: أكل وسط الربعة وتجنب إزالة تفتح دواراً أو تحصرنا)
  /// --------------------------------------------------------------------------
  int chooseBestRemoval(List<int> board, {bool isInitialPhase = false}) {
    final candidates = <int>[];
    final nonMillHuman = <int>[];
    for (int i = 0; i < 24; i++) {
      if (board[i] == human) {
        candidates.add(i);
        if (!isMill(board, i, human)) {
          nonMillHuman.add(i);
        }
      }
    }
    final validTargets = nonMillHuman.isNotEmpty ? nonMillHuman : candidates;

    int bestTarget = validTargets.first;
    int bestScore = -9999999;

    for (final target in validTargets) {
      final afterMyRemoval = List<int>.from(board)..[target] = empty;
      int score = 0;

      if (!isInitialPhase && countLegalMoves(afterMyRemoval, human) == 0) {
        return target;
      }

      // الخطة ج: أكل القطعة البيضاء في منتصف ربعة الكمبيوتر لتفعيل استمرار التهديد بالثبّت
      for (final p in rabaaPatterns) {
        if (p[0] == target &&
            p.sublist(1).every((arm) => board[arm] == ai)) {
          score += 1300;
        }
      }

      // كسر دوّار الخصم أو تهديداته
      score += (evaluateDawar(board, human) - evaluateDawar(afterMyRemoval, human)) * 2;

      if (opponentThreatensMillNextTurn(afterMyRemoval, false)) {
        score -= 800;
      }

      // التفكير العكسي للخطة ب: فحص أسوأ رد للخصم في الإزالة المقابلة
      int worstCaseAfterOppReply = 9999999;
      final aiPieces = <int>[];
      final aiNonMill = <int>[];
      for (int i = 0; i < 24; i++) {
        if (afterMyRemoval[i] == ai) {
          aiPieces.add(i);
          if (!isMill(afterMyRemoval, i, ai)) aiNonMill.add(i);
        }
      }
      final aiTargets = aiNonMill.isNotEmpty ? aiNonMill : aiPieces;

      for (final myLoss in aiTargets) {
        final afterBoth = List<int>.from(afterMyRemoval)..[myLoss] = empty;
        int replyEval = evaluateBoard(afterBoth, false);

        if (countMobilePieces(afterBoth, ai) <= 1) {
          replyEval -= 2600;
        }
        if (evaluateDawar(afterBoth, human) > 0) {
          replyEval -= 1900;
        }

        worstCaseAfterOppReply = min(worstCaseAfterOppReply, replyEval);
      }

      score += worstCaseAfterOppReply;

      if (score > bestScore) {
        bestScore = score;
        bestTarget = target;
      }
    }

    return bestTarget;
  }

  /// --------------------------------------------------------------------------
  /// 3) اختيار أفضل حركة في التحريك (الخطة أ + الدوّار الحاسم + الخطة ج)
  /// --------------------------------------------------------------------------
  ThabetMove chooseBestMove(List<int> board, {int searchDepth = 4}) {
    final legalMoves = <ThabetMove>[];
    for (int i = 0; i < 24; i++) {
      if (board[i] == ai) {
        for (final n in neighbors[i]) {
          if (board[n] == empty) {
            legalMoves.add(ThabetMove(from: i, to: n));
          }
        }
      }
    }

    if (legalMoves.isEmpty) return const ThabetMove(from: -1, to: -1);

    final urgentThreat = opponentThreatensMillNextTurn(board, false);
    final humanMovesNow = countLegalMoves(board, human);
    final humanIsTrapped = humanMovesNow <= 3 && !urgentThreat;

    ThabetMove bestMove = legalMoves.first;
    int bestScore = -9999999;

    for (final move in legalMoves) {
      final sim = List<int>.from(board)
        ..[move.from] = empty
        ..[move.to] = ai;

      final formsMill = isMill(sim, move.to, ai);
      int moveScore = 0;

      if (formsMill) {
        final removeIdx = chooseBestRemoval(sim);
        sim[removeIdx] = empty;
      }

      // الخطة أ: الحلقة التبادلية بين الحصار وتشغيل الدوّار/الثبّت عند تهديد الخصم
      if (urgentThreat) {
        if (formsMill) moveScore += 900;
        moveScore += evaluateDawar(sim, ai);
      } else if (humanIsTrapped) {
        final newHumanMoves = countLegalMoves(sim, human);
        moveScore += (humanMovesNow - newHumanMoves) * 280;
        if (!formsMill && evaluateDawar(sim, ai) > 0) {
          moveScore += 340;
        }
      } else {
        if (formsMill) moveScore += 650;
        moveScore += evaluateDawar(sim, ai);
      }

      moveScore += _minimaxMove(sim, searchDepth - 1, -9999999, 9999999, false);

      if (moveScore > bestScore) {
        bestScore = moveScore;
        bestMove = move;
      }
    }

    return bestMove;
  }

  int _minimaxMove(
      List<int> board, int depth, int alpha, int beta, bool isMaximizing) {
    final aiMoves = countLegalMoves(board, ai);
    final humanMoves = countLegalMoves(board, human);
    final aiCount = board.where((c) => c == ai).length;
    final humanCount = board.where((c) => c == human).length;

    if (depth == 0 ||
        aiMoves == 0 ||
        humanMoves == 0 ||
        aiCount <= 2 ||
        humanCount <= 2) {
      return evaluateBoard(board, false);
    }

    if (isMaximizing) {
      int maxEval = -9999999;
      for (int i = 0; i < 24; i++) {
        if (board[i] == ai) {
          for (final n in neighbors[i]) {
            if (board[n] == empty) {
              final sim = List<int>.from(board)
                ..[i] = empty
                ..[n] = ai;
              if (isMill(sim, n, ai)) {
                final target = _quickBestRemoval(sim, human);
                if (target != -1) sim[target] = empty;
              }
              final eval = _minimaxMove(sim, depth - 1, alpha, beta, false);
              maxEval = max(maxEval, eval);
              alpha = max(alpha, eval);
              if (beta <= alpha) break;
            }
          }
        }
      }
      return maxEval;
    } else {
      int minEval = 9999999;
      for (int i = 0; i < 24; i++) {
        if (board[i] == human) {
          for (final n in neighbors[i]) {
            if (board[n] == empty) {
              final sim = List<int>.from(board)
                ..[i] = empty
                ..[n] = human;
              if (isMill(sim, n, human)) {
                final target = _quickBestRemoval(sim, ai);
                if (target != -1) sim[target] = empty;
              }
              final eval = _minimaxMove(sim, depth - 1, alpha, beta, true);
              minEval = min(minEval, eval);
              beta = min(beta, eval);
              if (beta <= alpha) break;
            }
          }
        }
      }
      return minEval;
    }
  }

  int _quickBestRemoval(List<int> board, int victim) {
    int fallback = -1;
    for (int i = 0; i < 24; i++) {
      if (board[i] == victim) {
        fallback = i;
        if (!isMill(board, i, victim)) return i;
      }
    }
    return fallback;
  }
}
