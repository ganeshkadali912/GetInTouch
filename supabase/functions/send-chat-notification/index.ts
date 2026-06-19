// supabase/functions/send-chat-notification/index.ts

declare const Deno: any;

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { SignJWT, importPKCS8 } from "https://deno.land/x/jose@v4.14.0/index.ts";

const GCP_SERVICE_ACCOUNT_KEY_JSON = Deno.env.get("GCP_SERVICE_ACCOUNT_KEY");
let GCP_SERVICE_ACCOUNT_KEY: Record<string, any> | null = null;
try {
  if (GCP_SERVICE_ACCOUNT_KEY_JSON) {
    GCP_SERVICE_ACCOUNT_KEY = JSON.parse(GCP_SERVICE_ACCOUNT_KEY_JSON);
    console.log("GCP_SERVICE_ACCOUNT_KEY loaded: Parsed successfully.");
  } else {
    console.error("GCP_SERVICE_ACCOUNT_KEY is not set.");
  }
} catch (e) {
  console.error("Failed to parse GCP_SERVICE_ACCOUNT_KEY JSON:", e);
}

const SERVICE_ROLE_KEY = Deno.env.get("SERVICE_ROLE_KEY");
console.log("Service Role Key loaded:", SERVICE_ROLE_KEY ? "Loaded (not displayed)" : "NOT LOADED");

async function getAccessToken(): Promise<string> {
  if (!GCP_SERVICE_ACCOUNT_KEY) {
    throw new Error("GCP_SERVICE_ACCOUNT_KEY is not configured.");
  }

  const { private_key, client_email } = GCP_SERVICE_ACCOUNT_KEY;
  if (!private_key || !client_email) {
    throw new Error("Invalid GCP_SERVICE_ACCOUNT_KEY: missing private_key or client_email.");
  }

  const privateKeyCrypto = await importPKCS8(
    private_key,
    "RS256"
  );

  const header = {
    alg: "RS256",
    typ: "JWT",
  };

  const now = Math.floor(Date.now() / 1000);
  const expiration = now + 60 * 60; // 1 hour expiration

  const payload = {
    iss: client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    exp: expiration,
    iat: now,
  };

  const jwt = await new SignJWT(payload)
    .setProtectedHeader(header)
    .setExpirationTime(expiration)
    .setIssuedAt(now)
    .setAudience("https://oauth2.googleapis.com/token")
    .setIssuer(client_email)
    .sign(privateKeyCrypto);

  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }).toString(),
  });

  if (!tokenResponse.ok) {
    const errorBody = await tokenResponse.text();
    console.error(`Error fetching access token: Status ${tokenResponse.status}, Body: ${errorBody}`);
    throw new Error(`Failed to get access token: ${errorBody}`);
  }

  const tokenData = await tokenResponse.json();
  console.log("Access token obtained successfully.");
  return tokenData.access_token;
}

serve(async (req) => {
  if (!GCP_SERVICE_ACCOUNT_KEY) {
    console.error("GCP_SERVICE_ACCOUNT_KEY is not configured.");
    return new Response("GCP Service Account Key not configured.", { status: 500 });
  }
  if (!SERVICE_ROLE_KEY) {
    console.error("SERVICE_ROLE_KEY is not set in environment variables.");
    return new Response("Service Role Key not configured.", { status: 500 });
  }

  try {
    const payload = await req.json();
    console.log("Received webhook payload:", JSON.stringify(payload, null, 2));

    const newMessage = payload;

    const senderId = newMessage.sender_id;
    const chatId = newMessage.chat_id;
    const messageContent = newMessage.content;
    const messageType = newMessage.type;
    const mediaUrl = newMessage.media_url;

    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      SERVICE_ROLE_KEY
    );

    const { data: chatParticipants, error: chatParticipantsError } = await supabase
      .from('chat_participants')
      .select('user_id')
      .eq('chat_id', chatId)
      .neq('user_id', senderId);

    if (chatParticipantsError) {
      console.error("Error fetching chat participants:", chatParticipantsError);
      return new Response(JSON.stringify({ error: chatParticipantsError.message }), {
        headers: { "Content-Type": "application/json" },
        status: 500,
      });
    }

    if (!chatParticipants || chatParticipants.length === 0) {
      console.log("No other participants in the chat to notify, or chat_participants not configured.");
      return new Response(JSON.stringify({ message: "No recipients found in chat_participants." }), {
        headers: { "Content-Type": "application/json" },
        status: 200,
      });
    }

    const recipientId = chatParticipants[0].user_id;

    const { data: fcmTokens, error: fcmTokensError } = await supabase
      .from('user_fcm_tokens')
      .select('fcm_token')
      .eq('user_id', recipientId);

    if (fcmTokensError) {
      console.error("Error fetching FCM tokens:", fcmTokensError);
      return new Response(JSON.stringify({ error: fcmTokensError.message }), {
        headers: { "Content-Type": "application/json" },
        status: 500,
      });
    }

    if (!fcmTokens || fcmTokens.length === 0) {
      console.log(`No FCM token found for recipient ${recipientId}.`);
      return new Response(JSON.stringify({ message: "No FCM tokens found for recipient." }), {
        headers: { "Content-Type": "application/json" },
        status: 200,
      });
    }

    // Fetch sender's name AND profile_url for notification title and icon
    const { data: senderProfile, error: senderProfileError } = await supabase
      .from('users')
      .select('display_name, profile_url') // *** MODIFIED: Added profile_url ***
      .eq('id', senderId)
      .single();

    let senderName = "New Message";
    let senderProfileUrl: string | null = null; // *** NEW: Variable for profile URL ***
    if (senderProfileError) {
      console.warn("Error fetching sender profile:", senderProfileError);
    } else if (senderProfile) {
      if (senderProfile.display_name) {
        senderName = senderProfile.display_name;
      }
      if (senderProfile.profile_url) { // *** NEW: Assign profile URL ***
        senderProfileUrl = senderProfile.profile_url;
      }
    }

    let notificationBody = "";
    switch (messageType) {
      case 'text':
        notificationBody = messageContent;
        break;
      case 'image':
        notificationBody = "Sent a photo";
        if (messageContent) notificationBody += `: ${messageContent}`;
        break;
      case 'video':
        notificationBody = "Sent a video";
        if (messageContent) notificationBody += `: ${messageContent}`;
        break;
      case 'audio':
        notificationBody = "Sent a voice message";
        if (messageContent) notificationBody += `: ${messageContent}`;
        break;
      case 'incoming_call':  // NEW: Handle incoming call notifications
        notificationBody = "Incoming call";
        break;
      default:
        notificationBody = "Sent a message";
        break;
    }

    const fcmMessage = {
      message: {
        token: fcmTokens[0].fcm_token,
        notification: {
          title: senderName,
          body: notificationBody,
        },
        data: { // Data payload (can be used for deep linking or specific app logic)
          chat_id: chatId,
          sender_id: senderId,
          type: messageType,
          content: messageContent,
          media_url: mediaUrl || '',
          sender_profile_url: senderProfileUrl || '', // *** MODIFIED: Added sender_profile_url ***
          channelName: (messageType === 'incoming_call') ? chatId : undefined, // Add channelName for calls
          isVideo: (messageType === 'incoming_call') ? (newMessage.isVideo ? 'true' : 'false') : undefined, // Add isVideo for calls
        },
        android: {
          priority: "high",
          notification: {
            sound: "default",
          },
        },
        apns: { // For iOS (Apple Push Notification Service)
          payload: {
            aps: {
              sound: "default",
            },
          },
        },
      },
    };

    console.log("Sending FCM v1 message:", JSON.stringify(fcmMessage, null, 2));

    const accessToken = await getAccessToken();
    const projectId = GCP_SERVICE_ACCOUNT_KEY.project_id;

    const fcmEndpoint = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

    const fcmResponse = await fetch(fcmEndpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Authorization": `Bearer ${accessToken}`,
      },
      body: JSON.stringify(fcmMessage),
    });

    console.log("FCM API Raw Response Status (v1):", fcmResponse.status);

    if (!fcmResponse.ok) {
        const errorText = await fcmResponse.text();
        console.error(`FCM API Error (v1): Status ${fcmResponse.status}, Body: ${errorText}`);
        return new Response(JSON.stringify({ error: `FCM API Error (v1): Status ${fcmResponse.status}, Body: ${errorText}` }), {
            headers: { "Content-Type": "application/json" },
            status: 500,
        });
    }

    const fcmResult = await fcmResponse.json();
    console.log("FCM v1 raw response (JSON):", JSON.stringify(fcmResult, null, 2));

    if (fcmResult.name) {
      console.log("Notification sent successfully (v1 API). Message name:", fcmResult.name);
      return new Response(JSON.stringify({ message: "Notification sent successfully (v1 API).", fcm_result: fcmResult }), {
        headers: { "Content-Type": "application/json" },
        status: 200,
      });
    } else {
      console.error("FCM v1 error (no 'name' in response):", fcmResult);
      return new Response(JSON.stringify({ error: fcmResult }), {
        headers: { "Content-Type": "application/json" },
        status: 500,
      });
    }

  } catch (error) {
    console.error("Function execution error:", error);
    return new Response(JSON.stringify({ error: error.message, stack: error.stack }), {
      headers: { "Content-Type": "application/json" },
      status: 500,
    });
  }
});