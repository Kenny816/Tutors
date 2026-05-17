let localStream;
let peerConnection;
const config = { iceServers: [{ urls: 'stun:stun.l.google.com:19302' }] };
let socket;

function initVideoCall(socketIo) {
  socket = socketIo;
}

async function startLocalVideo() {
  localStream = await navigator.mediaDevices.getUserMedia({ video: true, audio: true });
  document.getElementById('local-video').srcObject = localStream;
}

async function createPeerConnection(roomId) {
  peerConnection = new RTCPeerConnection(config);
  peerConnection.onicecandidate = (event) => {
    if (event.candidate) {
      socket.emit('ice-candidate', { to: roomId, candidate: event.candidate });
    }
  };
  peerConnection.ontrack = (event) => {
    document.getElementById('remote-video').srcObject = event.streams[0];
  };
  localStream.getTracks().forEach(track => peerConnection.addTrack(track, localStream));
}

async function joinRoom(roomId) {
  await startLocalVideo();
  await createPeerConnection(roomId);
  socket.emit('join-room', roomId);
  // If we are the second user, create offer
  socket.on('user-joined', async (userId) => {
    const offer = await peerConnection.createOffer();
    await peerConnection.setLocalDescription(offer);
    socket.emit('offer', { to: userId, offer });
  });
  socket.on('offer', async ({ from, offer }) => {
    await peerConnection.setRemoteDescription(new RTCSessionDescription(offer));
    const answer = await peerConnection.createAnswer();
    await peerConnection.setLocalDescription(answer);
    socket.emit('answer', { to: from, answer });
  });
  socket.on('answer', async ({ answer }) => {
    await peerConnection.setRemoteDescription(new RTCSessionDescription(answer));
  });
  socket.on('ice-candidate', async ({ candidate }) => {
    await peerConnection.addIceCandidate(new RTCIceCandidate(candidate));
  });
  document.getElementById('video-container').style.display = 'flex';
}

function hangUp() {
  if (peerConnection) peerConnection.close();
  if (localStream) localStream.getTracks().forEach(track => track.stop());
  document.getElementById('video-container').style.display = 'none';
}
