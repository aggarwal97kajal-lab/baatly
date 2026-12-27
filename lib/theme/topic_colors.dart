import 'package:flutter/material.dart';

/// Topics inside a chat, in the order they are given out.
const topicColors = [Color(0xFF2F6F8F), Color(0xFF3E8E5A), Color(0xFF8A4FB0), Color(0xFFB0702A), Color(0xFFB8476B), Color(0xFF4B5FC0)];

/// Behind white text.
Color topicColor(int i) => topicColors[i % topicColors.length];

/// As text on the chat's own background.
Color topicInk(int i, bool dark) => dark ? Color.lerp(topicColor(i), Colors.white, 0.45)! : topicColor(i);
