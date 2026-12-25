/** Stable response shaping for feedback lists shared by HTTP route variants. */
type FeedbackListItem = {
  id: string;
  targetType: string;
  targetId: string | null;
  teacherId: string;
  createdAt: Date;
  status: string;
  commentsText: string;
  markers: Array<{ id: string; timeSeconds: number; text: string }>;
  teacher: { displayName: string };
};

export function serializeFeedback(feedback: FeedbackListItem[]) {
  return feedback.map((item) => ({
    id: item.id,
    targetType: item.targetType,
    targetId: item.targetId,
    teacherName: item.teacher.displayName,
    createdAt: item.createdAt,
    status: item.status,
    commentsText: item.commentsText,
    markers: item.markers.map(({ id, timeSeconds, text }) => ({ id, timeSeconds, text })),
  }));
}
