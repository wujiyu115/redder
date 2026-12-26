import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;
import 'package:html/dom.dart' as dom;
bool chunked=false;
final chunks=<String,List<String>>{};
List<String> split(String source){
 final blocks=<String>[];final domroot=parser.parseFragment(source);var pending='';int count=0;
 void flush(){if(pending.trim().isNotEmpty)blocks.add(pending);pending='';count=0;}
 for(final element in domroot.nodes){
  if(element is! dom.Element)continue;
  if(element.localName=='p'&&element.children.where((el)=>el.localName=='img').length>3){
    flush();for(final node in element.nodes){if(node is dom.Element&&node.localName=='img'){flush();blocks.add(node.outerHtml);}else if(node is dom.Element){if(node.localName!='br')pending+=node.outerHtml;}else if(node is dom.Text){pending+=node.text;}}flush();continue;
  }
  final html=element.outerHtml;
  if(html.length+pending.length>1400||count>=5||element.localName=='figure')flush();
  pending+=html;count++;if(element.localName=='figure')flush();
 }
 flush();return blocks;
}

final style=ValueNotifier<int>(0);
final qaLayout=StateProvider<int>((ref){void apply(){ref.controller.state=style.value;}style.addListener(apply);ref.onDispose(()=>style.removeListener(apply));return style.value;});
