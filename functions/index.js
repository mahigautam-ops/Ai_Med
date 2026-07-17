const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { onCall, onRequest } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const cors = require("cors")({ origin: true });

initializeApp();

const VAPI_API_KEY = defineSecret("VAPI_API_KEY");
const VAPI_PHONE_NUMBER_ID = defineSecret("VAPI_PHONE_NUMBER_ID");
const VAPI_ASSISTANT_ID = defineSecret("VAPI_ASSISTANT_ID");
const VAPI_WEBHOOK_SECRET = defineSecret("VAPI_WEBHOOK_SECRET");

/**
 * startVapiCall — Callable function triggered by the Flutter app.
 * Verifies auth, calls Vapi API to initiate outbound call to patient,
 * writes initial timeline event, returns callId.
 */
exports.startVapiCall = onCall(
  { secrets: [VAPI_API_KEY, VAPI_PHONE_NUMBER_ID, VAPI_ASSISTANT_ID] },
  async (request) => {
    if (!request.auth) {
      throw new Error("Unauthenticated: Must be logged in to start a call.");
    }

    const doctorPhone = request.auth.token.phone_number;
    if (!doctorPhone) {
      throw new Error("No phone number associated with authenticated user.");
    }

    const { patientPhone, patientName } = request.data;
    if (!patientPhone) {
      throw new Error("Missing required field: patientPhone");
    }

    const apiKey = VAPI_API_KEY.value();
    const phoneNumberId = VAPI_PHONE_NUMBER_ID.value();
    const assistantId = VAPI_ASSISTANT_ID.value();

    if (!apiKey || !phoneNumberId) {
      throw new Error("Vapi API key or phone number ID not configured. Please set VAPI_API_KEY and VAPI_PHONE_NUMBER_ID in Firebase secrets.");
    }

    // Call Vapi API to create outbound phone call
    const vapiResponse = await fetch("https://api.vapi.ai/phone/call/phone", {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        assistantId: assistantId,
        phoneNumberId: phoneNumberId,
        customer: {
          number: patientPhone,
          name: patientName || "Patient",
        },
      }),
    });

    const vapiData = await vapiResponse.json();

    if (!vapiResponse.ok) {
      const errorMsg = vapiData.message || vapiData.error || JSON.stringify(vapiData);
      throw new Error(`Vapi API error: ${errorMsg}`);
    }

    const vapiCallId = vapiData.id;
    if (!vapiCallId) {
      throw new Error("Vapi returned no call ID.");
    }

    // Write initial timeline event
    const db = getFirestore();
    const timelineRef = db
      .collection("users")
      .doc(doctorPhone)
      .collection("patients")
      .doc(patientPhone)
      .collection("timeline");

    await timelineRef.add({
      type: "vapi_call",
      vapiCallId: vapiCallId,
      status: "initiated",
      patientPhone: patientPhone,
      patientName: patientName || "",
      timestamp: new Date().toISOString(),
      initiatedBy: doctorPhone,
    });

    return { callId: vapiCallId, status: "initiated" };
  }
);

/**
 * vapiWebhook — Public HTTP endpoint for Vapi server-side events.
 * Receives call status updates, transcript, and summary from Vapi.
 * Updates the corresponding timeline event in Firestore.
 */
exports.vapiWebhook = onRequest(
  { secrets: [VAPI_WEBHOOK_SECRET, VAPI_API_KEY] },
  async (request, response) => {
    cors(request, response, async () => {
      if (request.method !== "POST") {
        response.status(405).json({ error: "Method not allowed" });
        return;
      }

      // Verify webhook signature
      const webhookSecret = VAPI_WEBHOOK_SECRET.value();
      const signature = request.headers["x-vapi-signature"];
      if (webhookSecret && signature) {
        const crypto = require("crypto");
        const body = JSON.stringify(request.body);
        const expectedSig = crypto
          .createHmac("sha256", webhookSecret)
          .update(body)
          .digest("hex");
        if (signature !== expectedSig) {
          response.status(401).json({ error: "Invalid signature" });
          return;
        }
      }

      const event = request.body;
      const callId = event.call?.id;
      const status = event.message?.type || event.call?.status;

      if (!callId) {
        response.status(200).json({ received: true });
        return;
      }

      try {
        const db = getFirestore();

        // Find the timeline event by vapiCallId across all doctors/patients
        const usersSnapshot = await db.collection("users").get();
        let timelineDocRef = null;
        let doctorPhone = null;
        let patientPhone = null;

        for (const userDoc of usersSnapshot.docs) {
          const patientsSnapshot = await db
            .collection("users")
            .doc(userDoc.id)
            .collection("patients")
            .get();

          for (const patientDoc of patientsSnapshot.docs) {
            const timelineSnapshot = await db
              .collection("users")
              .doc(userDoc.id)
              .collection("patients")
              .doc(patientDoc.id)
              .collection("timeline")
              .where("vapiCallId", "==", callId)
              .limit(1)
              .get();

            if (!timelineSnapshot.empty) {
              timelineDocRef = timelineSnapshot.docs[0].ref;
              doctorPhone = userDoc.id;
              patientPhone = patientDoc.id;
              break;
            }
          }
          if (timelineDocRef) break;
        }

        if (!timelineDocRef) {
          response.status(200).json({ received: true, note: "No matching timeline event" });
          return;
        }

        // Build update data based on event type
        const updateData = {};

        if (status === "ended" || status === "call.ended") {
          updateData.status = "ended";
          updateData.endedAt = new Date().toISOString();

          // Extract transcript
          const transcript = event.call?.transcript || "";
          if (transcript) {
            updateData.transcript = transcript;
          }

          // Extract duration
          const startedAt = event.call?.startedAt;
          const endedAt = event.call?.endedAt || new Date().toISOString();
          if (startedAt) {
            const durationMs = new Date(endedAt) - new Date(startedAt);
            updateData.duration = `${Math.floor(durationMs / 1000)}s`;
          }

          // Extract summary from analysis
          const analysis = event.call?.analysis || event.call?.summary;
          if (analysis) {
            updateData.aiSummary = {
              summary: typeof analysis === "string" ? analysis : analysis.summary || "",
              sentiment: analysis.sentiment || "",
            };
          }
        } else if (status === "started" || status === "call.started" || status === "ringing") {
          updateData.status = status.replace("call.", "");
        } else if (status === "updated") {
          // Partial updates (e.g. transcript chunks)
          if (event.call?.transcript) {
            updateData.transcript = event.call.transcript;
          }
        }

        if (Object.keys(updateData).length > 0) {
          await timelineDocRef.update(updateData);
        }

        // If call ended, update patient's last_call_date
        if (status === "ended" || status === "call.ended") {
          const patientRef = db
            .collection("users")
            .doc(doctorPhone)
            .collection("patients")
            .doc(patientPhone);

          await patientRef.update({
            last_call_date: new Date().toISOString(),
          });
        }

        response.status(200).json({ received: true });
      } catch (error) {
        console.error("Webhook processing error:", error);
        response.status(200).json({ received: true, error: error.message });
      }
    });
  }
);
