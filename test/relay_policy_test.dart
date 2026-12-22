import 'package:baatly/data/relay_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  RelayRole role(bool offline,{bool help=false,bool use=true,bool foreground=true,bool signedIn=true}) =>
      relayRole(foreground:foreground,signedIn:signedIn,offline:offline,enrolled:use,volunteer:help);
  test('lose internet, find a relay, restore normal messaging',(){
    expect([role(false),role(true),role(false)],[RelayRole.off,RelayRole.seek,RelayRole.off]);
  });
  test('volunteering is independent and stops offline or on pause',(){
    expect(role(false,help:true,use:false),RelayRole.help);
    expect(role(true,help:true,use:false),RelayRole.off);
    expect(role(true,help:true),RelayRole.seek);
    expect(role(false,help:true,foreground:false),RelayRole.off);
    expect(role(true,signedIn:false),RelayRole.off);
  });
  test('reject metadata, attachments, invalid text and wrong ids after decryption',(){
    final message = <String,dynamic>{'rid':'m','ts':42,'t':'नमस्ते 👋'};
    expect(validRelayedText(message,'m'),isTrue);
    expect(validRelayedText(message,'x'),isFalse);
    expect(validRelayedText({...message,'t':'  '},'m'),isFalse);
    for(final field in ['md','file','voice','lp','edit','ttl']) {
      expect(validRelayedText({...message,field:{}},'m'),isFalse);
    }
  });
}
