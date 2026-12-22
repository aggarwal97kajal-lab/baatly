"""Private pilot gateway. The operator never needs phone keys or plaintext."""
import base64
import os
import queue
import re
import time
import requests
from meshtastic.serial_interface import SerialInterface
from meshtastic.protobuf.portnums_pb2 import PRIVATE_APP
from pubsub import pub

def main():
    url = os.environ['BAATLY_API'].rstrip('/') + '/v1/radio/exchange'
    token = os.environ['BAATLY_GATEWAY_TOKEN']
    nodes = list(dict.fromkeys(os.environ['BAATLY_NODES'].split(',')))
    if not url.startswith('https://') or not all(re.fullmatch('[0-9a-f]{8}', n) for n in nodes):
        raise ValueError('Use an HTTPS API and comma-separated 8-digit lowercase node IDs')
    incoming = queue.Queue(maxsize=64)

    def receive(packet, interface):
        data = packet.get('decoded', {})
        sender = f"{packet.get('from',0):08x}" if isinstance(packet.get("from"),int) else packet.get("fromId","").removeprefix("!")
        payload = data.get('payload',b'')
        if (sender in nodes and data.get('portnum') in ('PRIVATE_APP',PRIVATE_APP)
                and packet.get('channel',0) == 0 and isinstance(payload,bytes)
                and 65 <= len(payload) <= 220):
            try:
                incoming.put_nowait((sender,base64.urlsafe_b64encode(payload).decode().rstrip('=')))
            except queue.Full:
                pass  # Endpoint retries independently.

    def exchange(node, frame=None):
        r = requests.post(url,json={'node':node,**({'frame':frame} if frame else {})},
                          headers={'Authorization':'Bearer '+token},timeout=10,allow_redirects=False)
        if r.status_code != 200:
            print('Exchange failed',r.status_code,flush=True)
            return None
        return r.json().get('frame')

    pub.subscribe(receive,'meshtastic.receive')
    radio = SerialInterface(devPath=os.environ['BAATLY_SERIAL'])
    try:
        i = 0
        due = 0
        while True:
            try:
                if time.monotonic() >= due:
                    due = time.monotonic()+max(15,int(os.getenv('POLL_SECONDS','30')))
                    node = nodes[i % len(nodes)]
                    i += 1
                    frame = exchange(node)
                    if frame:
                        payload = base64.urlsafe_b64decode(frame+'='*(-len(frame)%4))
                        if 65 <= len(payload) <= 220:
                            radio.sendData(payload,destinationId='!'+node,portNum=PRIVATE_APP,
                                           channelIndex=0,wantAck=False)
                try:
                    sender, frame = incoming.get(timeout=1)
                    exchange(sender,frame)
                except queue.Empty:
                    pass
            except (ValueError,requests.RequestException):
                print('Exchange unavailable. Retrying.',flush=True)
                time.sleep(5)
    finally:
        radio.close()

if __name__ == '__main__':
    main()
