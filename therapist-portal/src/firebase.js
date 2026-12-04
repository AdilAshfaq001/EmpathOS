
import { initializeApp } from "firebase/app";
import { getFirestore } from "firebase/firestore";
import { getAuth } from "firebase/auth";


const firebaseConfig = {
  apiKey: "AIzaSyD9TX32riLAvqjtQjXrP6cNR0oHK80_VHE",
  authDomain: "empathos-b9b6e.firebaseapp.com",
  projectId: "empathos-b9b6e",
  storageBucket: "empathos-b9b6e.firebasestorage.app",
  messagingSenderId: "995411221177",
  appId: "1:995411221177:web:018d2af7f87ad21f601968"
};


const app = initializeApp(firebaseConfig);
export const db = getFirestore(app);
export const auth = getAuth(app);